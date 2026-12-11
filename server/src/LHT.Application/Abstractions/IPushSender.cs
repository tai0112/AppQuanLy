namespace LHT.Application.Abstractions;

/// <summary>Gửi thông báo đẩy (FCM → APNs) khi người dùng không mở app.</summary>
public interface IPushSender
{
    Task SendAsync(Guid userId, string title, string? body, object? data, CancellationToken ct = default);

    async Task SendManyAsync(
        IReadOnlyCollection<Guid> userIds,
        string title,
        string? body,
        IReadOnlyDictionary<string, string>? data = null,
        CancellationToken ct = default)
    {
        foreach (var uid in userIds)
            await SendAsync(uid, title, body, data, ct);
    }

    /// <summary>
    /// Gửi và báo lại người nhận cần THỬ LẠI (lỗi tạm thời của nhà cung cấp: mạng, 5xx, quá hạn mức) — dùng cho hàng đợi đẩy.
    /// Mặc định: gửi như <see cref="SendManyAsync"/>, ném lỗi = mọi người nhận cần thử lại.
    /// </summary>
    async Task<PushDelivery> DeliverAsync(
        IReadOnlyCollection<Guid> userIds,
        string title,
        string? body,
        IReadOnlyDictionary<string, string>? data = null,
        CancellationToken ct = default)
    {
        try
        {
            await SendManyAsync(userIds, title, body, data, ct);
            return PushDelivery.Ok;
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            return new PushDelivery(userIds.ToHashSet(), ex.Message);
        }
    }
}

/// <summary>Kết quả gửi: người nhận cần thử lại (rỗng = xong) và lỗi tóm tắt.</summary>
public sealed record PushDelivery(IReadOnlySet<Guid> RetryUserIds, string? Error)
{
    public static readonly PushDelivery Ok = new(new HashSet<Guid>(), null);
}
