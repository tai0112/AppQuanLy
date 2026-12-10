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
}
