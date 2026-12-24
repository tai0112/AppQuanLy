using LHT.Application.Abstractions;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using Microsoft.EntityFrameworkCore;

namespace LHT.Application.Features.Social;

/// <summary>
/// Xử lý hàng đợi thông báo đẩy tin nhắn (bảng HangDoiThongBaoDay). Một lượt <see cref="RunOnceAsync"/>:
///  1. Nhận việc: UPDATE có điều kiện (chưa xong, tới hạn, không ai giữ hoặc hết hạn giữ) gán mã lượt + hạn giữ.
///     SQL Server kiểm lại điều kiện sau khi khoá dòng → hai worker (hai máy chủ) không nhận cùng một dòng.
///  2. Xét lại lúc gửi (không phải lúc gửi tin): tin đã thu hồi / xoá, người nhận đã rời phòng, tắt tiếng, chặn nhau,
///     tắt thông báo chat → bỏ qua; "ẩn nội dung trên màn khoá" → nội dung chung chung.
///  3. Gửi; người nhận lỗi tạm thời → thử lại theo backoff, quá <see cref="MaxAttempts"/> lần thì bỏ cuộc.
/// Giao ít nhất một lần: worker chết sau khi FCM nhận nhưng trước khi ghi "xong" → hết hạn giữ, lượt sau gửi lại (trùng).
/// </summary>
public sealed class ChatPushDispatcher(IAppDbContext db, IPushSender push, TimeProvider clock)
{
    public const int MaxAttempts = 8;
    public const int BatchSize = 100;
    public static readonly TimeSpan Lease = TimeSpan.FromMinutes(2);

    /// <summary>Tin quá cũ thì không báo nữa (máy chủ dừng lâu / hàng đợi tồn) — thông báo trễ hàng giờ gây nhiễu.</summary>
    public static readonly TimeSpan MaxAge = TimeSpan.FromHours(6);

    /// <summary>Chờ trước lần thử thứ n+1: 5s, 10s, 20s … tối đa 30 phút.</summary>
    public static TimeSpan Backoff(int attempts) => TimeSpan.FromSeconds(Math.Min(5 * Math.Pow(2, Math.Max(0, attempts - 1)), 1800));

    private IQueryable<PushOutbox> Due(DateTimeOffset now) => db.Set<PushOutbox>()
        .Where(o => o.SentAt == null && o.GaveUpAt == null && o.NextAttemptAt <= now && (o.ClaimedUntil == null || o.ClaimedUntil < now));

    /// <summary>Xử lý một lô; trả số dòng đã nhận việc (bằng <see cref="BatchSize"/> → còn việc, gọi tiếp ngay).</summary>
    public async Task<int> RunOnceAsync(CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var candidates = await Due(now).OrderBy(o => o.NextAttemptAt).Select(o => o.Id).Take(BatchSize).ToListAsync(ct);
        if (candidates.Count == 0) return 0;

        var token = Guid.NewGuid();
        var until = now + Lease;
        await Due(now).Where(o => candidates.Contains(o.Id))
            .ExecuteUpdateAsync(s => s
                .SetProperty(o => o.ClaimToken, token)
                .SetProperty(o => o.ClaimedUntil, until)
                .SetProperty(o => o.Attempts, o => o.Attempts + 1), ct);
        var rows = await db.Set<PushOutbox>().AsNoTracking().Where(o => o.ClaimToken == token).ToListAsync(ct);
        if (rows.Count == 0) return 0; // worker khác đã nhận hết

        foreach (var group in rows.GroupBy(r => r.MessageId))
            await DispatchMessageAsync(group.Key, group.ToList(), token, ct);
        return rows.Count;
    }

    private async Task DispatchMessageAsync(Guid messageId, List<PushOutbox> rows, Guid token, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var msg = await db.Set<Message>().IgnoreQueryFilters().AsNoTracking().FirstOrDefaultAsync(m => m.Id == messageId, ct);
        if (msg is null || msg.DeletedAt is not null || msg.RecalledAt is not null)
        {
            await DoneAsync(rows.Select(r => r.Id), token, "Bỏ qua: tin đã thu hồi / xoá", ct);
            return;
        }
        if (now - msg.ServerReceivedAt > MaxAge)
        {
            await DoneAsync(rows.Select(r => r.Id), token, "Bỏ qua: tin quá cũ", ct);
            return;
        }

        var conv = await db.Set<Conversation>().AsNoTracking().FirstOrDefaultAsync(c => c.Id == msg.ConversationId, ct);
        var recipients = rows.Select(r => r.RecipientUserId).ToList();
        // Xét lại tại thời điểm gửi: vẫn là thành viên và không tắt tiếng phòng
        var active = conv is null ? [] : (await db.Set<ConversationMember>().AsNoTracking()
            .Where(m => m.ConversationId == conv.Id && recipients.Contains(m.MemberUserId) && !m.IsMuted)
            .Select(m => m.MemberUserId).ToListAsync(ct)).ToHashSet();
        var sender = msg.SenderId;
        var blocked = (await db.Set<Friendship>().AsNoTracking()
            .Where(f => f.Status == FriendshipStatus.Blocked &&
                ((f.RequesterId == sender && recipients.Contains(f.AddresseeId)) || (f.AddresseeId == sender && recipients.Contains(f.RequesterId))))
            .Select(f => f.RequesterId == sender ? f.AddresseeId : f.RequesterId)
            .ToListAsync(ct)).ToHashSet();
        var prefs = await db.Set<AppSettings>().AsNoTracking()
            .Where(s => recipients.Contains(s.UserId))
            .ToDictionaryAsync(s => s.UserId, s => s.NotificationJson, ct);

        var normal = new List<Guid>();
        var hidden = new List<Guid>();
        var skipped = new List<Guid>();
        foreach (var uid in recipients.Distinct())
        {
            var (enabled, hidePreview) = ChatService.ParseChatNotifyPrefs(prefs.GetValueOrDefault(uid));
            if (!active.Contains(uid) || blocked.Contains(uid) || !enabled) skipped.Add(uid);
            else if (hidePreview) hidden.Add(uid);
            else normal.Add(uid);
        }
        var rowOf = rows.ToDictionary(r => r.RecipientUserId, r => r);
        if (skipped.Count > 0)
            await DoneAsync(skipped.Select(u => rowOf[u].Id), token, "Bỏ qua: người nhận tắt / chặn / đã rời phòng", ct);
        if (normal.Count == 0 && hidden.Count == 0) return;

        var senderName = await db.Set<User>().IgnoreQueryFilters().Where(u => u.Id == sender).Select(u => u.DisplayName).FirstOrDefaultAsync(ct) ?? "";
        var isGroup = conv!.Type == ConversationType.Group;
        // Tin địa điểm (Map V5): không đưa tên / toạ độ vào thông báo đẩy
        var preview = msg.Type switch
        {
            MessageType.Image => "Đã gửi một ảnh",
            MessageType.Location => "Đã chia sẻ một địa điểm",
            _ => msg.Content ?? "",
        };
        var data = new Dictionary<string, string>
        {
            ["type"] = "chat",
            ["conversationId"] = conv.Id.ToString(),
            ["messageId"] = msg.Id.ToString(),
            ["senderId"] = sender.ToString(),
            ["conversationType"] = ((int)conv.Type).ToString(),
        };

        async Task SendAsync(List<Guid> users, string title, string body)
        {
            if (users.Count == 0) return;
            PushDelivery result;
            try
            {
                result = await push.DeliverAsync(users, title, body, data, ct);
            }
            catch (Exception ex) when (ex is not OperationCanceledException || !ct.IsCancellationRequested)
            {
                result = new PushDelivery(users.ToHashSet(), ex.Message);
            }
            var ok = users.Where(u => !result.RetryUserIds.Contains(u)).Select(u => rowOf[u].Id).ToList();
            if (ok.Count > 0) await DoneAsync(ok, token, null, ct);
            foreach (var u in users.Where(result.RetryUserIds.Contains))
                await RetryAsync(rowOf[u], token, result.Error, ct);
        }

        await SendAsync(normal, isGroup ? (conv.Name ?? "Nhóm chat") : senderName, isGroup ? $"{senderName}: {preview}" : preview);
        await SendAsync(hidden, isGroup ? (conv.Name ?? "Nhóm chat") : "Tin nhắn mới", isGroup ? "Có tin nhắn mới trong nhóm" : "Bạn có tin nhắn mới");
    }

    // Chỉ cập nhật dòng còn do lượt này giữ (hết hạn giữ và worker khác đã nhận lại → không ghi đè kết quả của họ)
    private Task DoneAsync(IEnumerable<Guid> ids, Guid token, string? note, CancellationToken ct)
    {
        var list = ids.ToList();
        var now = clock.GetUtcNow();
        return db.Set<PushOutbox>().Where(o => list.Contains(o.Id) && o.ClaimToken == token)
            .ExecuteUpdateAsync(s => s
                .SetProperty(o => o.SentAt, now)
                .SetProperty(o => o.ClaimToken, (Guid?)null)
                .SetProperty(o => o.ClaimedUntil, (DateTimeOffset?)null)
                .SetProperty(o => o.LastError, note)
                .SetProperty(o => o.UpdatedAt, now), ct);
    }

    private Task RetryAsync(PushOutbox row, Guid token, string? error, CancellationToken ct)
    {
        var now = clock.GetUtcNow();
        var attempts = row.Attempts; // đã +1 lúc nhận việc
        var err = error is { Length: > 500 } ? error[..500] : error;
        var giveUp = attempts >= MaxAttempts;
        var next = now + Backoff(attempts);
        return db.Set<PushOutbox>().Where(o => o.Id == row.Id && o.ClaimToken == token)
            .ExecuteUpdateAsync(s => s
                .SetProperty(o => o.GaveUpAt, giveUp ? now : null)
                .SetProperty(o => o.NextAttemptAt, next)
                .SetProperty(o => o.ClaimToken, (Guid?)null)
                .SetProperty(o => o.ClaimedUntil, (DateTimeOffset?)null)
                .SetProperty(o => o.LastError, err)
                .SetProperty(o => o.UpdatedAt, now), ct);
    }

    /// <summary>Xoá dòng đã xong / bỏ cuộc cũ hơn <paramref name="keep"/> (bảng không phình mãi).</summary>
    public Task<int> CleanupAsync(TimeSpan keep, CancellationToken ct)
    {
        var cutoff = clock.GetUtcNow() - keep;
        return db.Set<PushOutbox>().IgnoreQueryFilters()
            .Where(o => (o.SentAt != null && o.SentAt < cutoff) || (o.GaveUpAt != null && o.GaveUpAt < cutoff))
            .ExecuteDeleteAsync(ct);
    }
}
