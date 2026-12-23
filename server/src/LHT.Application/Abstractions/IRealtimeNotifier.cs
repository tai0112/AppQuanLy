namespace LHT.Application.Abstractions;

/// <summary>Gửi sự kiện realtime qua SignalR, không phụ thuộc trực tiếp vào SignalR.</summary>
public interface IRealtimeNotifier
{
    /// <summary>Gửi tới mọi kết nối ChatHub của các user.</summary>
    Task ToUsersChatAsync(IEnumerable<Guid> userIds, string method, object payload, CancellationToken ct = default);

    /// <summary>Gửi tới mọi kết nối NotificationHub của các user.</summary>
    Task ToUsersAsync(IEnumerable<Guid> userIds, string method, object payload, CancellationToken ct = default);

    /// <summary>User có đang online (có ít nhất 1 kết nối) không.</summary>
    bool IsOnline(Guid userId);

    /// <summary>
    /// Gỡ mọi kết nối ChatHub của các user khỏi nhóm realtime của một phòng (bị xoá khỏi nhóm / rời / giải tán).
    /// Mặc định không làm gì (bản cài đặt không có nhóm theo phòng).
    /// </summary>
    Task RemoveFromConversationAsync(IEnumerable<Guid> userIds, Guid conversationId, CancellationToken ct = default) => Task.CompletedTask;
}
