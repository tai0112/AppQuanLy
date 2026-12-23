using LHT.Application.Common;
using Microsoft.Extensions.Options;

namespace LHT.Api.Common.Limits;

/// <summary>
/// Kiểm tra tần suất theo chính sách cho MỘT tài khoản — dùng chung cho middleware HTTP, bộ lọc hub SignalR và các giới hạn phụ
/// phải đọc body mới biết (chuyển tiếp tin). Khoá = "{chính sách}|u:{sub}" → mọi thiết bị / kết nối của một tài khoản dùng chung.
/// </summary>
public sealed class RequestLimitGuard(IOptionsMonitor<RequestLimitOptions> options, SlidingWindowLimiter rate)
{
    public RequestPolicyOptions Policy(string name)
        => options.CurrentValue.Policies.TryGetValue(name, out var p) ? p : throw new InvalidOperationException($"Thiếu chính sách giới hạn {name}");

    public static string Who(System.Security.Claims.ClaimsPrincipal? user, string? fallback)
        => user?.FindFirst("sub")?.Value is { Length: > 0 } sub ? $"u:{sub}" : $"ip:{fallback}";

    /// <summary>null = được phép (đã tính lượt); khác null = lỗi 429 RATE_LIMITED kèm Retry-After.</summary>
    public LimitException? TryAcquire(string policy, string who)
    {
        var p = Policy(policy);
        var key = $"{policy}|{who}";
        var windows = new List<(string, int, TimeSpan)>(2) { (key, p.PermitLimit, TimeSpan.FromSeconds(p.WindowSeconds)) };
        if (p.BurstLimit > 0) windows.Add(($"{key}#burst", p.BurstLimit, TimeSpan.FromSeconds(p.BurstWindowSeconds)));
        if (rate.TryAcquireAll(windows, out var wait)) return null;
        var s = Math.Max(1, (int)Math.Ceiling(wait.TotalSeconds));
        // Báo cửa sổ đang chặn: nếu chờ ≤ cửa sổ ngắn thì đó là giới hạn dồn dập
        var burst = p.BurstLimit > 0 && wait <= TimeSpan.FromSeconds(p.BurstWindowSeconds);
        var (limit, unit) = burst ? (p.BurstLimit, $"requests/{p.BurstWindowSeconds}s") : (p.PermitLimit, $"requests/{p.WindowSeconds}s");
        return new LimitException(ErrorCodes.RateLimited, "Thao tác quá nhanh, vui lòng thử lại sau", 429, null, limit, unit, s);
    }

    /// <summary>Như <see cref="TryAcquire"/> nhưng ném lỗi (dùng trong action / service sau khi đã đọc body).</summary>
    public void Enforce(string policy, string who)
    {
        if (TryAcquire(policy, who) is { } e) throw e;
    }
}
