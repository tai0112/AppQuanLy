using LHT.Application.Abstractions;
using LHT.Application.Common;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;

namespace LHT.Application.Features.Social;

/// <summary>
/// Map V6 — chia sẻ vị trí trực tiếp có thời hạn (15 phút / 1 giờ / 8 giờ). Mặc định tắt; người dùng tự bắt đầu, chọn người nhận
/// (cả phòng chat hoặc bạn bè chọn riêng), độ chính xác và thời hạn.
///
/// Máy chủ là nơi quyết định:
///  - Hạn cuối UTC (<see cref="LiveShare.ExpiresAt"/>) kiểm ở MỌI lối đọc / ghi / phát — job dọn dẹp trễ cũng không cho cập nhật lọt qua.
///  - Người nhận tính lại TẠI THỜI ĐIỂM đọc / phát: phòng → thành viên hiện tại (người chia sẻ cũng phải còn là thành viên), trừ người có
///    chặn với người chia sẻ; bạn bè → người được chọn mà vẫn còn là bạn và không chặn. Kết nối lại chỉ đọc qua API → không trả lại cho
///    người đã mất quyền.
///  - Chỉ giữ điểm MỚI NHẤT (ghi đè trên dòng phiên, không có bảng lịch sử). Gói cũ (quá <see cref="LiveShareOptions.StaleAfterSeconds"/>)
///    hoặc sai thứ tự (Seq / thời điểm không mới hơn) bị bỏ. Dừng / hết hạn → xoá toạ độ.
///  - Toạ độ không bao giờ vào thông báo đẩy, nhật ký (logger chỉ ghi Id / số lượng) hay URL (điểm gửi trong body; đường dẫn
///    <c>/api/v1/live-shares</c> không lưu body ở nhật ký API).
/// Sự kiện realtime: <c>LiveShareUpdated</c> (điểm / tạm dừng / phiên mới — dựng riêng từng người nhận), <c>LiveShareEnded</c>.
/// </summary>
public class LiveShareService(
    IAppDbContext db, SocialLookup lookup, IRealtimeNotifier realtime, IOptionsMonitor<LiveShareOptions>? options = null, IPushSender? push = null,
    TimeProvider? clock = null, ILogger<LiveShareService>? log = null)
{
    public const string PushTitle = "Vị trí trực tiếp";

    private DateTimeOffset Now => (clock ?? TimeProvider.System).GetUtcNow();
    private LiveShareOptions Opt => options?.CurrentValue ?? new LiveShareOptions();

    public LiveShareConfigDto Config()
    {
        var o = Opt;
        return new LiveShareConfigDto(o.Enabled, o.Enabled && o.BackgroundAllowed, o.EffectiveDurations, o.MinIntervalSeconds, o.StaleAfterSeconds, o.PausedAfterSeconds);
    }

    // ───────────────────────────── Bắt đầu

    public async Task<LiveShareDto> StartAsync(Guid me, StartLiveShareRequest req, CancellationToken ct)
    {
        var o = Opt;
        if (!o.Enabled) throw new AppException(ErrorCodes.LiveShareDisabled, "Chia sẻ vị trí trực tiếp đang tạm tắt", 403);
        if (req.Id == Guid.Empty) throw AppException.Validation(new { id = "Bắt buộc" });
        if (!o.EffectiveDurations.Contains(req.DurationMinutes))
            throw AppException.Validation(new { durationMinutes = $"Chọn thời hạn {string.Join(" / ", o.EffectiveDurations.Select(DurationLabel))}" });
        if (!Enum.IsDefined(req.Precision)) throw AppException.Validation(new { precision = "Mức chính xác không hợp lệ" });
        var now = Now;

        var existing = await db.Set<LiveShare>().IgnoreQueryFilters().AsNoTracking().FirstOrDefaultAsync(s => s.Id == req.Id, ct);
        if (existing is not null)
        {
            if (existing.UserId == me && IsLive(existing, now, o)) return (await BuildAsync([existing], [me], now, ct))[(me, existing.Id)];
            throw new AppException(ErrorCodes.Conflict, "Mã phiên chia sẻ đã được dùng", 409);
        }

        var friends = req.RecipientIds?.Distinct().Where(x => x != Guid.Empty).ToList() ?? [];
        if ((req.ConversationId is null) == (friends.Count == 0))
            throw AppException.Validation(new { recipients = "Chọn một cuộc trò chuyện hoặc ít nhất một người bạn" });
        LiveShareTarget target;
        if (req.ConversationId is { } cid)
        {
            target = LiveShareTarget.Conversation;
            if (!await IsMemberAsync(me, cid, ct)) throw AppException.Forbidden("Bạn không thuộc cuộc trò chuyện này");
            var isDirect = await db.Set<Conversation>().AnyAsync(c => c.Id == cid && c.Type == ConversationType.Direct, ct);
            if (isDirect)
            {
                var others = await db.Set<ConversationMember>().Where(m => m.ConversationId == cid && m.MemberUserId != me).Select(m => m.MemberUserId).ToListAsync(ct);
                foreach (var u in others)
                    if (await lookup.IsBlockedEitherWayAsync(me, u, ct)) throw AppException.Forbidden("Không thể chia sẻ với người này");
            }
        }
        else
        {
            target = LiveShareTarget.Friends;
            if (friends.Count > o.MaxRecipients) throw AppException.Validation(new { recipientIds = $"Tối đa {o.MaxRecipients} người" });
            if (friends.Contains(me)) throw AppException.Validation(new { recipientIds = "Không chọn chính mình" });
            var myFriends = (await lookup.FriendIdsAsync(me, ct)).ToHashSet();
            var blocked = (await lookup.BlockedIdsAsync(me, ct)).ToHashSet();
            if (friends.Any(f => !myFriends.Contains(f) || blocked.Contains(f))) throw AppException.Forbidden("Chỉ chia sẻ được với bạn bè hiện tại");
        }

        // Một phiên chưa dừng / người (MAP-01): bắt đầu phiên mới thay phiên cũ (người nhận cũ nhận LiveShareEnded) — nguyên tử ở CSDL, kể cả
        // khi hai máy cùng chủ bắt đầu cùng lúc trên hai tiến trình API. Sự kiện / thông báo đẩy chỉ phát SAU commit.
        LiveShare share;
        List<ClosedShare> closed;
        for (var attempt = 1; ; attempt++)
        {
            try
            {
                var (created, same, done) = await ReplaceAsync(me, req, target, friends, o, now, ct);
                if (same is not null)
                {
                    // Cùng mã đã có (yêu cầu gửi lại / chạy song song): trả đúng phiên đó nếu còn chạy; đã dừng → 409, không hồi sinh, không đụng phiên mới hơn.
                    if (same.UserId == me && IsLive(same, now, o)) return (await BuildAsync([same], [me], now, ct))[(me, same.Id)];
                    throw new AppException(ErrorCodes.Conflict, "Mã phiên chia sẻ đã được dùng", 409);
                }
                (share, closed) = (created!, done);
                break;
            }
            catch (DbUpdateException ex) when (IsUniqueViolation(ex, OpenSessionIndex))
            {
                // Tiến trình không lấy khoá (API bản cũ lúc deploy cuốn chiếu) vừa chen một phiên khác: transaction đã rollback (phiên cũ còn nguyên);
                // làm lại trong khoá — phiên chen vào sẽ bị thay. Không nuốt lỗi khác.
                db.ChangeTracker.Clear();
                if (attempt >= 3) throw new AppException(ErrorCodes.Busy, "Có phiên chia sẻ khác vừa bắt đầu cùng lúc, vui lòng thử lại", 503);
            }
            catch (DbUpdateException ex) when (IsUniqueViolation(ex, PrimaryKey))
            {
                // Cùng mã vừa được tạo bởi đường ghi không lấy khoá → xử lý như yêu cầu gửi lại.
                db.ChangeTracker.Clear();
                var winner = await db.Set<LiveShare>().IgnoreQueryFilters().AsNoTracking().FirstOrDefaultAsync(s => s.Id == req.Id, ct);
                if (winner is null) throw;
                if (winner.UserId == me && IsLive(winner, now, o)) return (await BuildAsync([winner], [me], now, ct))[(me, winner.Id)];
                throw new AppException(ErrorCodes.Conflict, "Mã phiên chia sẻ đã được dùng", 409);
            }
        }

        foreach (var c in closed)
        {
            log?.LogInformation("Dừng chia sẻ vị trí {LiveShareId}: {Reason}", c.Id, c.Reason);
            await SafeChatAsync(realtime, [.. c.Audience, me], "LiveShareEnded", new { id = c.Id, reason = c.Reason }, ct);
        }

        var audience = await AudienceAsync(share, requireOwnerMember: true, ct);
        log?.LogInformation("Bắt đầu chia sẻ vị trí {LiveShareId}: {Count} người nhận, {Minutes} phút", share.Id, audience.Count, share.DurationMinutes);
        var dtos = await BuildAsync([share], [.. audience, me], now, ct);
        foreach (var uid in audience) await SafeChatAsync([uid], "LiveShareUpdated", dtos[(uid, share.Id)], ct);
        if (push is not null && audience.Count > 0)
        {
            // Thông báo đẩy CHỈ báo có phiên — không toạ độ, không địa chỉ.
            var name = (await lookup.UserAsync(me, ct)).DisplayName;
            var data = new Dictionary<string, string> { ["type"] = "liveShare", ["liveShareId"] = share.Id.ToString() };
            if (share.ConversationId is { } c) data["conversationId"] = c.ToString();
            try
            {
                await push.SendManyAsync(audience, PushTitle, $"{name} đang chia sẻ vị trí trực tiếp với bạn ({DurationLabel(share.DurationMinutes)})", data, ct);
            }
            catch (Exception ex) when (ex is not OperationCanceledException)
            {
                log?.LogWarning("Không gửi được thông báo bắt đầu chia sẻ vị trí {LiveShareId}", share.Id);
            }
        }
        return dtos[(me, share.Id)];
    }

    // ───────────────────────────── Cập nhật điểm / tạm dừng

    /// <summary>
    /// Ghi điểm MỚI NHẤT (ghi đè). 410 khi phiên đã dừng / hết hạn / người chia sẻ không còn ở phòng (kể cả job hết hạn chưa chạy).
    /// Gói cũ hoặc sai thứ tự → Accepted = false, không lưu, không phát.
    /// </summary>
    public async Task<LiveSharePointResult> UpdatePointAsync(Guid me, Guid id, LiveSharePointRequest req, CancellationToken ct)
    {
        var o = Opt;
        var s = await db.Set<LiveShare>().AsNoTracking().FirstOrDefaultAsync(x => x.Id == id && x.UserId == me, ct)
            ?? throw AppException.NotFound("Phiên chia sẻ không tồn tại");
        var now = Now;
        await EnsureLiveAsync(s, now, o, ct);
        if (req.Seq <= 0) throw AppException.Validation(new { seq = "Số thứ tự không hợp lệ" });
        var (lat, lng) = SharedPlaceService.Coord(req.Latitude, req.Longitude, s.Precision, required: true, "latitude");
        // Gần đúng: không lộ sai số thật (vòng ~1 km do app vẽ). Chính xác: chỉ nhận số hợp lý.
        double? acc = s.Precision == PlacePrecision.Approximate || req.AccuracyMeters is not { } a || double.IsNaN(a) || a < 0 || a > 100_000
            ? null : Math.Round(a, 1);
        var age = Math.Max(0, req.AgeMs);
        if (age > o.StaleAfterSeconds * 1000L) return new LiveSharePointResult(false, "stale", s.ExpiresAt, s.PointAt, now);
        var pointAt = now.AddMilliseconds(-age);
        if (req.Seq <= s.PointSeq || (s.PointAt is { } last && pointAt <= last)) return new LiveSharePointResult(false, "out_of_order", s.ExpiresAt, s.PointAt, now);

        // Ghi có điều kiện (một câu lệnh): hai gói song song không thể ghi đè ngược thứ tự; phiên vừa dừng / hết hạn không nhận thêm.
        var rows = await db.Set<LiveShare>()
            .Where(x => x.Id == id && x.StoppedAt == null && x.ExpiresAt > now && x.PointSeq < req.Seq && (x.PointAt == null || x.PointAt < pointAt))
            .ExecuteUpdateAsync(u => u
                .SetProperty(x => x.Latitude, lat).SetProperty(x => x.Longitude, lng).SetProperty(x => x.AccuracyMeters, acc)
                .SetProperty(x => x.PointAt, pointAt).SetProperty(x => x.PointSeq, req.Seq)
                .SetProperty(x => x.PausedAt, (DateTimeOffset?)null).SetProperty(x => x.PauseReason, (LiveSharePauseReason?)null)
                .SetProperty(x => x.UpdatedAt, now), ct);
        if (rows == 0)
        {
            var cur = await db.Set<LiveShare>().AsNoTracking().FirstAsync(x => x.Id == id, ct);
            await EnsureLiveAsync(cur, now, o, ct);
            return new LiveSharePointResult(false, "out_of_order", cur.ExpiresAt, cur.PointAt, now);
        }
        s.Latitude = lat;
        s.Longitude = lng;
        s.AccuracyMeters = acc;
        s.PointAt = pointAt;
        s.PointSeq = req.Seq;
        s.PausedAt = null;
        s.PauseReason = null;
        await BroadcastAsync(s, now, ct);
        return new LiveSharePointResult(true, null, s.ExpiresAt, pointAt, now);
    }

    /// <summary>App báo tạm dừng (thoát app khi không bật chạy nền, tắt GPS, mất quyền…). Người nhận thấy "Tạm dừng" + giờ cập nhật cuối.</summary>
    public async Task<LiveShareDto> PauseAsync(Guid me, Guid id, LiveSharePauseReason reason, CancellationToken ct)
    {
        if (!Enum.IsDefined(reason)) throw AppException.Validation(new { reason = "Lý do không hợp lệ" });
        var o = Opt;
        var s = await db.Set<LiveShare>().FirstOrDefaultAsync(x => x.Id == id && x.UserId == me, ct) ?? throw AppException.NotFound("Phiên chia sẻ không tồn tại");
        var now = Now;
        await EnsureLiveAsync(s, now, o, ct);
        if (s.PausedAt is null || s.PauseReason != reason)
        {
            s.PausedAt = now;
            s.PauseReason = reason;
            await db.SaveChangesAsync(ct);
            await BroadcastAsync(s, now, ct);
        }
        return (await BuildAsync([s], [me], now, ct))[(me, s.Id)];
    }

    // ───────────────────────────── Dừng

    /// <summary>
    /// Người chia sẻ dừng (idempotent: phiên đã dừng / hết hạn → vẫn trả OK để app gửi lại yêu cầu dừng sau khi có mạng mà không lỗi).
    /// Người nhận nhận <c>LiveShareEnded</c>; toạ độ bị xoá.
    /// </summary>
    public async Task StopAsync(Guid me, Guid id, CancellationToken ct)
    {
        var s = await db.Set<LiveShare>().IgnoreQueryFilters().AsNoTracking().FirstOrDefaultAsync(x => x.Id == id, ct);
        if (s is null || s.UserId != me) throw AppException.NotFound("Phiên chia sẻ không tồn tại");
        if (s.StoppedAt is not null || s.DeletedAt is not null) return;
        await EndAsync(id, s.ExpiresAt <= Now ? LiveShareStopReason.Expired : LiveShareStopReason.Stopped, ct);
    }

    // ───────────────────────────── Đọc

    /// <summary>Phiên đang chạy của chính mình (để app hiện "Đang chia sẻ" / khôi phục sau khi mở lại).</summary>
    public async Task<List<LiveShareDto>> MineAsync(Guid me, CancellationToken ct)
    {
        var now = Now;
        if (!Opt.Enabled) return [];
        var rows = await db.Set<LiveShare>().AsNoTracking().Where(s => s.UserId == me && s.StoppedAt == null && s.ExpiresAt > now).ToListAsync(ct);
        var dtos = await BuildAsync(rows, [me], now, ct);
        return rows.Select(r => dtos[(me, r.Id)]).ToList();
    }

    /// <summary>
    /// Phiên người khác đang chia sẻ VỚI MÌNH tại thời điểm gọi (sau khi mở phòng / mở bản đồ / kết nối lại). [conversationId] → chỉ phòng đó
    /// (không còn là thành viên → 403); phòng 1-1 gồm cả phiên "bạn bè chọn riêng" của người kia có mình.
    /// </summary>
    public async Task<List<LiveShareDto>> VisibleAsync(Guid me, Guid? conversationId, CancellationToken ct)
    {
        var now = Now;
        if (conversationId is { } c && !await IsMemberAsync(me, c, ct)) throw AppException.Forbidden("Bạn không thuộc cuộc trò chuyện này");
        if (!Opt.Enabled) return [];
        var blocked = await lookup.BlockedIdsAsync(me, ct);
        var friends = await lookup.FriendIdsAsync(me, ct);
        var myRooms = db.Set<ConversationMember>().Where(m => m.MemberUserId == me).Select(m => m.ConversationId);
        var q = db.Set<LiveShare>().AsNoTracking().Where(s => s.StoppedAt == null && s.ExpiresAt > now && s.UserId != me && !blocked.Contains(s.UserId)
            && ((s.Target == LiveShareTarget.Conversation && s.ConversationId != null && myRooms.Contains(s.ConversationId.Value)
                    && db.Set<ConversationMember>().Any(m => m.ConversationId == s.ConversationId && m.MemberUserId == s.UserId))
                || (s.Target == LiveShareTarget.Friends && friends.Contains(s.UserId)
                    && db.Set<LiveShareRecipient>().Any(r => r.LiveShareId == s.Id && r.RecipientUserId == me))));
        if (conversationId is { } cid)
        {
            var direct = await db.Set<Conversation>().AnyAsync(x => x.Id == cid && x.Type == ConversationType.Direct, ct);
            var others = direct
                ? await db.Set<ConversationMember>().Where(m => m.ConversationId == cid && m.MemberUserId != me).Select(m => m.MemberUserId).ToListAsync(ct)
                : [];
            q = q.Where(s => s.ConversationId == cid || (s.Target == LiveShareTarget.Friends && others.Contains(s.UserId)));
        }
        var rows = await q.OrderByDescending(s => s.CreatedAt).Take(200).ToListAsync(ct);
        var dtos = await BuildAsync(rows, [me], now, ct);
        return rows.Select(r => dtos[(me, r.Id)]).ToList();
    }

    public async Task<LiveShareDto> GetAsync(Guid me, Guid id, CancellationToken ct)
    {
        var now = Now;
        var s = await db.Set<LiveShare>().AsNoTracking().FirstOrDefaultAsync(x => x.Id == id, ct);
        if (s is null || !IsLive(s, now, Opt)) throw AppException.NotFound("Phiên chia sẻ đã kết thúc");
        if (s.UserId != me && !(await AudienceAsync(s, requireOwnerMember: true, ct)).Contains(me)) throw AppException.NotFound("Phiên chia sẻ đã kết thúc");
        return (await BuildAsync([s], [me], now, ct))[(me, s.Id)];
    }

    // ───────────────────────────── Hết hạn / mất quyền (job + móc từ các dịch vụ khác)

    /// <summary>Job nền: dừng phiên quá hạn (hoặc mọi phiên khi tắt tính năng) + xoá hẳn phiên đã dừng lâu. Trả về số phiên vừa dừng.</summary>
    public async Task<int> SweepAsync(CancellationToken ct)
    {
        var o = Opt;
        var now = Now;
        var due = await db.Set<LiveShare>().AsNoTracking().Where(s => s.StoppedAt == null && (!o.Enabled || s.ExpiresAt <= now))
            .OrderBy(s => s.ExpiresAt).Select(s => new { s.Id, s.ExpiresAt }).Take(500).ToListAsync(ct);
        foreach (var d in due)
            await EndAsync(d.Id, d.ExpiresAt <= now ? LiveShareStopReason.Expired : LiveShareStopReason.Disabled, ct);
        var cutoff = now.AddDays(-Math.Max(1, o.RetainEndedDays));
        var old = db.Set<LiveShare>().IgnoreQueryFilters().Where(s => s.StoppedAt != null && s.StoppedAt < cutoff).Select(s => s.Id);
        await db.Set<LiveShareRecipient>().IgnoreQueryFilters().Where(r => old.Contains(r.LiveShareId)).ExecuteDeleteAsync(ct);
        await db.Set<LiveShare>().IgnoreQueryFilters().Where(s => s.StoppedAt != null && s.StoppedAt < cutoff).ExecuteDeleteAsync(ct);
        return due.Count;
    }

    /// <summary>Dừng mọi phiên đang chạy của một người (đăng xuất, xoá tài khoản).</summary>
    public static async Task StopAllForUserAsync(IAppDbContext db, IRealtimeNotifier? realtime, Guid userId, LiveShareStopReason reason, CancellationToken ct)
    {
        try
        {
            var rt = realtime ?? NullRealtime.Instance;
            var svc = new LiveShareService(db, new SocialLookup(db, rt), rt);
            var ids = await db.Set<LiveShare>().AsNoTracking().Where(s => s.UserId == userId && s.StoppedAt == null).Select(s => s.Id).ToListAsync(ct);
            foreach (var id in ids) await svc.EndAsync(id, reason, ct);
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            // Thao tác chính đã commit; phiên vẫn bị kiểm quyền / hạn ở mọi lần đọc / ghi / phát.
        }
    }

    /// <summary>
    /// Hai người vừa chặn / huỷ kết bạn: phiên đang chạy của người này mà người kia đang nhận → người kia nhận <c>LiveShareEnded</c>
    /// (app bỏ ngay khỏi RAM; như người chia sẻ dừng với riêng họ — không tiết lộ ai chặn ai). Mọi lần đọc / phát sau đó đã tự loại họ.
    /// </summary>
    /// [blocked] = chặn (mất cả phiên chia sẻ vào phòng chung); huỷ kết bạn chỉ mất phiên "bạn bè chọn riêng" (phòng chung vẫn xem được).
    public static async Task OnRelationshipLostAsync(IAppDbContext db, IRealtimeNotifier realtime, Guid a, Guid b, bool blocked, CancellationToken ct)
    {
        try
        {
            foreach (var (owner, viewer) in new[] { (a, b), (b, a) })
            {
                var ids = await db.Set<LiveShare>().AsNoTracking()
                    .Where(s => s.UserId == owner && s.StoppedAt == null
                        && ((s.Target == LiveShareTarget.Friends && db.Set<LiveShareRecipient>().Any(r => r.LiveShareId == s.Id && r.RecipientUserId == viewer))
                            || (blocked && s.Target == LiveShareTarget.Conversation
                                && db.Set<ConversationMember>().Any(m => m.ConversationId == s.ConversationId && m.MemberUserId == viewer))))
                    .Select(s => s.Id).ToListAsync(ct);
                foreach (var id in ids) await SafeChatAsync(realtime, [viewer], "LiveShareEnded", new { id, reason = (LiveShareStopReason?)null }, ct);
            }
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            // Thao tác chặn / huỷ kết bạn đã commit; quyền vẫn được kiểm lại ở mọi lần đọc / phát nên không lộ thêm điểm nào.
        }
    }

    /// <summary>
    /// [userId] vừa rời / bị xoá khỏi phòng: phiên của họ chia sẻ vào phòng đó dừng ngay (lý do rời phòng); họ nhận <c>LiveShareEnded</c> cho
    /// phiên của người khác trong phòng. Gọi SAU khi đã ghi việc rời phòng.
    /// </summary>
    public static async Task OnLeftConversationAsync(IAppDbContext db, SocialLookup lookup, IRealtimeNotifier realtime, Guid userId, Guid conversationId, CancellationToken ct)
    {
        try
        {
            var svc = new LiveShareService(db, lookup, realtime);
            var rows = await db.Set<LiveShare>().AsNoTracking()
                .Where(s => s.ConversationId == conversationId && s.Target == LiveShareTarget.Conversation && s.StoppedAt == null)
                .Select(s => new { s.Id, s.UserId }).ToListAsync(ct);
            foreach (var r in rows)
            {
                if (r.UserId == userId) await svc.EndAsync(r.Id, LiveShareStopReason.LeftConversation, ct);
                else await SafeChatAsync(realtime, [userId], "LiveShareEnded", new { id = r.Id, reason = (LiveShareStopReason?)null }, ct);
            }
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            // Thao tác chính đã commit; phiên vẫn bị kiểm quyền / hạn ở mọi lần đọc / ghi / phát.
        }
    }

    /// <summary>Phòng bị giải tán: dừng mọi phiên chia sẻ vào phòng.</summary>
    public static async Task OnConversationClosedAsync(IAppDbContext db, SocialLookup lookup, IRealtimeNotifier realtime, Guid conversationId, IReadOnlyCollection<Guid> formerMembers, CancellationToken ct)
    {
        try
        {
            var svc = new LiveShareService(db, lookup, realtime);
            var rows = await db.Set<LiveShare>().AsNoTracking()
                .Where(s => s.ConversationId == conversationId && s.StoppedAt == null).Select(s => s.Id).ToListAsync(ct);
            foreach (var id in rows)
            {
                await svc.EndAsync(id, LiveShareStopReason.LeftConversation, ct);
                await SafeChatAsync(realtime, formerMembers, "LiveShareEnded", new { id, reason = LiveShareStopReason.LeftConversation }, ct);
            }
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            // Thao tác chính đã commit; phiên vẫn bị kiểm quyền / hạn ở mọi lần đọc / ghi / phát.
        }
    }

    // ───────────────────────────── Thay phiên nguyên tử (MAP-01)

    /// <summary>Unique filtered index: tối đa một phiên chưa dừng, chưa xoá / chủ (<c>DungLuc IS NULL AND NgayXoa IS NULL</c>).</summary>
    public const string OpenSessionIndex = "UX_ChiaSeViTri_NguoiDungId_DangChay";
    private const string PrimaryKey = "PK_ChiaSeViTri";

    private sealed record ClosedShare(Guid Id, LiveShareStopReason Reason, List<Guid> Audience);

    /// <summary>
    /// Trong MỘT transaction, giữ khoá theo chủ (sp_getapplock — có hiệu lực giữa nhiều tiến trình API): kiểm lại mã, đóng mọi phiên chưa dừng
    /// của chủ (quá hạn mà job chưa dọn → "hết hạn", còn lại → "thay phiên mới"), rồi tạo phiên + người nhận. Lỗi ở bất kỳ bước nào → rollback,
    /// phiên cũ vẫn chạy. Trả về phiên vừa tạo, HOẶC phiên đã có cùng mã (không ghi gì), kèm danh sách phiên đã đóng để phát sự kiện sau commit.
    /// </summary>
    private async Task<(LiveShare? Created, LiveShare? Same, List<ClosedShare> Closed)> ReplaceAsync(
        Guid me, StartLiveShareRequest req, LiveShareTarget target, List<Guid> friends, LiveShareOptions o, DateTimeOffset now, CancellationToken ct)
    {
        LiveShare? created = null, same = null;
        List<ClosedShare> closed = [];

        async Task Work()
        {
            (created, same, closed) = (null, null, []);
            db.ChangeTracker.Clear();
            await db.AcquireAppLockAsync($"live-share:{me:N}", ct);
            same = await db.Set<LiveShare>().IgnoreQueryFilters().AsNoTracking().FirstOrDefaultAsync(s => s.Id == req.Id, ct);
            if (same is not null) return;
            var running = await db.Set<LiveShare>().Where(s => s.UserId == me && s.StoppedAt == null).ToListAsync(ct);
            foreach (var r in running)
            {
                var reason = r.ExpiresAt <= now ? LiveShareStopReason.Expired : LiveShareStopReason.Replaced;
                closed.Add(new ClosedShare(r.Id, reason, await AudienceAsync(r, requireOwnerMember: false, ct)));
                MarkEnded(r, reason, now);
            }
            // Đóng TRƯỚC rồi mới thêm (lệnh riêng): index lọc theo DungLuc, EF không tự xếp UPDATE trước INSERT theo bộ lọc.
            if (running.Count > 0) await db.SaveChangesAsync(ct);
            var share = new LiveShare
            {
                Id = req.Id, UserId = me, Target = target, ConversationId = req.ConversationId, Precision = req.Precision, DurationMinutes = req.DurationMinutes,
                Background = req.Background && o.BackgroundAllowed, ExpiresAt = now.AddMinutes(req.DurationMinutes),
            };
            db.Set<LiveShare>().Add(share);
            foreach (var f in friends)
                db.Set<LiveShareRecipient>().Add(new LiveShareRecipient { Id = Guid.CreateVersion7(), LiveShareId = share.Id, RecipientUserId = f });
            await db.SaveChangesAsync(ct);
            created = share;
        }

        try
        {
            if (!db.IsRelationalDatabase) await Work();
            else
                await db.Database.CreateExecutionStrategy().ExecuteAsync(async () =>
                {
                    await using var tx = await db.Database.BeginTransactionAsync(ct);
                    await Work();
                    await tx.CommitAsync(ct);
                });
        }
        catch
        {
            db.ChangeTracker.Clear(); // các thay đổi đã rollback — không để dòng "đã dừng" ảo trong bộ nhớ
            throw;
        }
        return (created, same, closed);
    }

    /// <summary>Lỗi trùng khoá (SQL Server 2601 / 2627) của đúng ràng buộc [name]; mọi lỗi CSDL khác không khớp.</summary>
    private static bool IsUniqueViolation(DbUpdateException ex, string name)
    {
        for (var e = ex.InnerException; e is not null; e = e.InnerException)
            if (e is System.Data.Common.DbException dbe && dbe.GetType().GetProperty("Number")?.GetValue(dbe) is int n && (n == 2601 || n == 2627)
                && dbe.Message.Contains(name, StringComparison.OrdinalIgnoreCase))
                return true;
        return false;
    }

    /// <summary>Đánh dấu kết thúc: xoá toạ độ, ghi lý do. Hết hạn → thời điểm dừng = hạn cuối (job / lần đọc tới trễ không kéo dài).</summary>
    private static void MarkEnded(LiveShare s, LiveShareStopReason reason, DateTimeOffset now)
    {
        s.StoppedAt = reason == LiveShareStopReason.Expired && s.ExpiresAt < now ? s.ExpiresAt : now;
        s.StopReason = reason;
        s.Latitude = null;
        s.Longitude = null;
        s.AccuracyMeters = null;
        s.PausedAt = null;
        s.PauseReason = null;
    }

    // ───────────────────────────── Lõi

    private static bool IsLive(LiveShare s, DateTimeOffset now, LiveShareOptions o) => o.Enabled && s.StoppedAt is null && s.DeletedAt is null && s.ExpiresAt > now;

    /// <summary>Phiên còn nhận cập nhật? Không → dừng ngay (nếu chưa) rồi 410 — job hết hạn trễ không ảnh hưởng.</summary>
    private async Task EnsureLiveAsync(LiveShare s, DateTimeOffset now, LiveShareOptions o, CancellationToken ct)
    {
        LiveShareStopReason? end = null;
        if (s.StoppedAt is not null) end = s.StopReason ?? LiveShareStopReason.Stopped;
        else if (!o.Enabled) end = LiveShareStopReason.Disabled;
        else if (s.ExpiresAt <= now) end = LiveShareStopReason.Expired;
        else if (s.Target == LiveShareTarget.Conversation && s.ConversationId is { } c && !await IsMemberAsync(s.UserId, c, ct)) end = LiveShareStopReason.LeftConversation;
        if (end is not { } reason) return;
        if (s.StoppedAt is null) await EndAsync(s.Id, reason, ct);
        throw new AppException(ErrorCodes.LiveShareEnded, reason switch
        {
            LiveShareStopReason.Expired => "Phiên chia sẻ vị trí đã hết hạn",
            LiveShareStopReason.Disabled => "Chia sẻ vị trí trực tiếp đang tạm tắt",
            LiveShareStopReason.LeftConversation => "Bạn không còn ở cuộc trò chuyện này",
            _ => "Phiên chia sẻ vị trí đã dừng",
        }, 410, new { reason });
    }

    /// <summary>Dừng một phiên (nếu chưa dừng): xoá toạ độ, ghi lý do, báo người nhận hiện tại + các máy của người chia sẻ.</summary>
    private async Task EndAsync(Guid id, LiveShareStopReason reason, CancellationToken ct)
    {
        var now = Now;
        var s = await db.Set<LiveShare>().FirstOrDefaultAsync(x => x.Id == id, ct);
        if (s is null || s.StoppedAt is not null) return;
        var audience = await AudienceAsync(s, requireOwnerMember: false, ct);
        MarkEnded(s, reason, now);
        await db.SaveChangesAsync(ct);
        log?.LogInformation("Dừng chia sẻ vị trí {LiveShareId}: {Reason}", id, reason);
        await SafeChatAsync(realtime, [.. audience, s.UserId], "LiveShareEnded", new { id, reason }, ct);
    }

    /// <summary>
    /// Người nhận TẠI THỜI ĐIỂM gọi (không gồm người chia sẻ). [requireOwnerMember]: phòng mà người chia sẻ đã rời → không còn ai nhận
    /// (khi dừng thì vẫn báo các thành viên còn lại để họ bỏ ngay).
    /// </summary>
    private async Task<List<Guid>> AudienceAsync(LiveShare s, bool requireOwnerMember, CancellationToken ct)
    {
        var blocked = (await lookup.BlockedIdsAsync(s.UserId, ct)).ToHashSet();
        if (s.Target == LiveShareTarget.Conversation && s.ConversationId is { } c)
        {
            var members = await db.Set<ConversationMember>().AsNoTracking().Where(m => m.ConversationId == c).Select(m => m.MemberUserId).ToListAsync(ct);
            if (requireOwnerMember && !members.Contains(s.UserId)) return [];
            return members.Where(u => u != s.UserId && !blocked.Contains(u)).ToList();
        }
        var picked = await db.Set<LiveShareRecipient>().AsNoTracking().Where(r => r.LiveShareId == s.Id).Select(r => r.RecipientUserId).ToListAsync(ct);
        var friends = (await lookup.FriendIdsAsync(s.UserId, ct)).ToHashSet();
        return picked.Where(u => friends.Contains(u) && !blocked.Contains(u)).ToList();
    }

    private async Task BroadcastAsync(LiveShare s, DateTimeOffset now, CancellationToken ct)
    {
        var audience = await AudienceAsync(s, requireOwnerMember: true, ct);
        if (audience.Count == 0) return;
        var dtos = await BuildAsync([s], audience, now, ct);
        foreach (var uid in audience) await SafeChatAsync([uid], "LiveShareUpdated", dtos[(uid, s.Id)], ct);
    }

    private async Task<Dictionary<(Guid Viewer, Guid Share), LiveShareDto>> BuildAsync(IReadOnlyList<LiveShare> rows, IReadOnlyCollection<Guid> viewers, DateTimeOffset now, CancellationToken ct)
    {
        var result = new Dictionary<(Guid, Guid), LiveShareDto>();
        if (rows.Count == 0) return result;
        var users = await lookup.UsersAsync(rows.Select(r => r.UserId), ct);
        var ids = rows.Where(r => r.Target == LiveShareTarget.Friends).Select(r => r.Id).ToList();
        var recips = ids.Count == 0 ? [] : await db.Set<LiveShareRecipient>().AsNoTracking().Where(r => ids.Contains(r.LiveShareId))
            .Select(r => new { r.LiveShareId, r.RecipientUserId }).ToListAsync(ct);
        foreach (var s in rows)
            foreach (var v in viewers)
                result[(v, s.Id)] = new LiveShareDto(
                    s.Id, users.TryGetValue(s.UserId, out var u) ? u : new UserSummary(s.UserId, "", "Người dùng LinTin", null, false), s.Target, s.ConversationId, s.Precision, s.DurationMinutes, s.Background, s.CreatedAt, s.ExpiresAt,
                    s.Latitude, s.Longitude, s.AccuracyMeters, s.PointAt, s.PausedAt, s.PauseReason, now,
                    v == s.UserId ? recips.Where(r => r.LiveShareId == s.Id).Select(r => r.RecipientUserId).ToList() : null);
        return result;
    }

    private Task<bool> IsMemberAsync(Guid me, Guid conversationId, CancellationToken ct)
        => db.Set<ConversationMember>().AnyAsync(m => m.ConversationId == conversationId && m.MemberUserId == me, ct);

    private Task SafeChatAsync(IReadOnlyCollection<Guid> userIds, string method, object payload, CancellationToken ct) => SafeChatAsync(realtime, userIds, method, payload, ct);

    private static async Task SafeChatAsync(IRealtimeNotifier realtime, IReadOnlyCollection<Guid> userIds, string method, object payload, CancellationToken ct)
    {
        if (userIds.Count == 0) return;
        try
        {
            await realtime.ToUsersChatAsync(userIds.Distinct(), method, payload, ct);
        }
        catch
        {
            // Lỗi SignalR không làm thất bại thao tác đã commit; app đọc lại qua API (kiểm quyền) khi kết nối lại.
        }
    }

    private sealed class NullRealtime : IRealtimeNotifier
    {
        public static readonly NullRealtime Instance = new();
        public Task ToUsersChatAsync(IEnumerable<Guid> userIds, string method, object payload, CancellationToken ct = default) => Task.CompletedTask;
        public Task ToUsersAsync(IEnumerable<Guid> userIds, string method, object payload, CancellationToken ct = default) => Task.CompletedTask;
        public bool IsOnline(Guid userId) => false;
    }

    public static string DurationLabel(int minutes) => minutes % 60 == 0 ? $"{minutes / 60} giờ" : $"{minutes} phút";
}
