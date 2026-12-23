using System.Collections.Concurrent;
using System.Reflection;
using LHT.Api.Common.Limits;
using Microsoft.AspNetCore.SignalR;

namespace LHT.Api.Hubs;

/// <summary>
/// Gắn chính sách tần suất (mục RequestLimits:Policies) cho một phương thức hub. Khoá theo tài khoản ("sub") → dùng chung mọi kết nối /
/// thiết bị. <see cref="DropWhenLimited"/> = true: lượt vượt bị BỎ LẶNG LẼ (không phát, không báo lỗi, không ngắt kết nối) — hợp với
/// sự kiện thoáng qua như "đang gõ"; false: trả HubException cho lời gọi đó (kết nối vẫn giữ).
/// </summary>
[AttributeUsage(AttributeTargets.Method)]
public sealed class HubRatePolicyAttribute(string name) : Attribute
{
    public string Name { get; } = name;
    public bool DropWhenLimited { get; init; }
}

/// <summary>
/// Bộ lọc riêng cho ChatHub (KHÔNG gắn cho NotificationHub). Chạy trước phương thức hub, chỉ ghi log mã chính sách + Id người dùng.
/// </summary>
public sealed class ChatHubLimitFilter(RequestLimitGuard guard, ILogger<ChatHubLimitFilter> log) : IHubFilter
{
    private static readonly ConcurrentDictionary<MethodInfo, HubRatePolicyAttribute?> Cache = new();

    public async ValueTask<object?> InvokeMethodAsync(HubInvocationContext ctx, Func<HubInvocationContext, ValueTask<object?>> next)
    {
        var attr = Cache.GetOrAdd(ctx.HubMethod, m => m.GetCustomAttribute<HubRatePolicyAttribute>());
        if (attr is not null && guard.TryAcquire(attr.Name, RequestLimitGuard.Who(ctx.Context.User, ctx.Context.ConnectionId)) is { } limited)
        {
            if (attr.DropWhenLimited) return null;
            log.LogInformation("Giới hạn tần suất hub {Policy}: {User}", attr.Name, ctx.Context.UserIdentifier);
            throw new HubException($"{limited.Code}: {limited.Message} (thử lại sau {limited.RetryAfterSeconds} giây)");
        }
        return await next(ctx);
    }
}

/// <summary>Kết nối ChatHub đang mở theo người dùng (trong tiến trình) — để gỡ khỏi nhóm phòng khi người đó mất tư cách thành viên.</summary>
public sealed class ChatConnectionRegistry
{
    private readonly ConcurrentDictionary<Guid, ConcurrentDictionary<string, byte>> _byUser = new();

    public void Add(Guid userId, string connectionId) => _byUser.GetOrAdd(userId, _ => new()).TryAdd(connectionId, 0);

    public void Remove(Guid userId, string connectionId)
    {
        if (!_byUser.TryGetValue(userId, out var set)) return;
        set.TryRemove(connectionId, out _);
        if (set.IsEmpty) _byUser.TryRemove(new KeyValuePair<Guid, ConcurrentDictionary<string, byte>>(userId, set));
    }

    public IReadOnlyList<string> Connections(Guid userId) => _byUser.TryGetValue(userId, out var set) ? set.Keys.ToList() : [];
}
