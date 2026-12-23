using System.Security.Cryptography;
using System.Text;
using LHT.Application.Common;
using Microsoft.Extensions.Options;

namespace LHT.Api.Common.Limits;

/// <summary>
/// Giãn đăng nhập sai (P1) — mục "AuthLimits" (đọc nóng, kiểm tra khi khởi động). Chỉ TẠM GIÃN có thời hạn, không bao giờ khoá tài khoản:
///  • cùng tên đăng nhập + cùng IP: <see cref="FailuresPerLoginIp"/> lần sai / <see cref="LoginIpWindowSeconds"/> giây (mặc định 5 / phút);
///  • cùng tên đăng nhập, mọi IP (dò mật khẩu phân tán): <see cref="FailuresPerLogin"/> / <see cref="LoginWindowSeconds"/>;
///  • cùng IP, mọi tên đăng nhập (thử danh sách tài khoản): <see cref="FailuresPerIp"/> / <see cref="IpWindowSeconds"/>.
/// Đếm theo CHUỖI đăng nhập đã chuẩn hoá (băm), không phân biệt tài khoản có tồn tại hay không → phản hồi không lộ tài khoản.
/// Bộ đếm nằm trong RAM từng tiến trình (như RequestLimits): N tiến trình ⇒ mức thực ≤ N × cấu hình; restart xoá bộ đếm.
/// </summary>
public sealed class AuthLimitOptions
{
    public const string Section = "AuthLimits";

    public int FailuresPerLoginIp { get; set; } = 5;
    public int LoginIpWindowSeconds { get; set; } = 60;
    public int FailuresPerLogin { get; set; } = 20;
    public int LoginWindowSeconds { get; set; } = 900;
    public int FailuresPerIp { get; set; } = 50;
    public int IpWindowSeconds { get; set; } = 300;
}

public sealed class AuthLimitOptionsValidator : IValidateOptions<AuthLimitOptions>
{
    public ValidateOptionsResult Validate(string? name, AuthLimitOptions o)
    {
        var e = new List<string>();
        void Range(string k, int v, int min, int max)
        {
            if (v < min || v > max) e.Add($"AuthLimits:{k} phải trong [{min}, {max}]");
        }
        Range(nameof(o.FailuresPerLoginIp), o.FailuresPerLoginIp, 1, 1000);
        Range(nameof(o.LoginIpWindowSeconds), o.LoginIpWindowSeconds, 1, 86_400);
        Range(nameof(o.FailuresPerLogin), o.FailuresPerLogin, 1, 10_000);
        Range(nameof(o.LoginWindowSeconds), o.LoginWindowSeconds, 1, 86_400);
        Range(nameof(o.FailuresPerIp), o.FailuresPerIp, 1, 100_000);
        Range(nameof(o.IpWindowSeconds), o.IpWindowSeconds, 1, 86_400);
        return e.Count == 0 ? ValidateOptionsResult.Success : ValidateOptionsResult.Fail(e);
    }
}

public sealed class LoginThrottle(IOptionsMonitor<AuthLimitOptions> options, SlidingWindowLimiter rate)
{
    /// <summary>Khoá không chứa chuỗi đăng nhập gốc (không giữ / không log định danh người dùng gõ).</summary>
    public static string LoginKey(string? login)
    {
        var norm = (login ?? "").Trim().ToLowerInvariant();
        return Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(norm)))[..24];
    }

    private IEnumerable<(string Key, int Limit, TimeSpan Window)> Keys(string login, string ip)
    {
        var o = options.CurrentValue;
        var l = LoginKey(login);
        yield return ($"authfail|li:{l}|{ip}", o.FailuresPerLoginIp, TimeSpan.FromSeconds(o.LoginIpWindowSeconds));
        yield return ($"authfail|l:{l}", o.FailuresPerLogin, TimeSpan.FromSeconds(o.LoginWindowSeconds));
        yield return ($"authfail|ip:{ip}", o.FailuresPerIp, TimeSpan.FromSeconds(o.IpWindowSeconds));
    }

    /// <summary>null = được thử; khác null = 429 RATE_LIMITED + Retry-After (chung một câu báo cho mọi trường hợp).</summary>
    public LimitException? Check(string login, string ip)
    {
        var wait = TimeSpan.Zero;
        foreach (var (key, limit, window) in Keys(login, ip))
            if (rate.IsFull(key, limit, window, out var w) && w > wait) wait = w;
        if (wait <= TimeSpan.Zero) return null;
        var s = Math.Max(1, (int)Math.Ceiling(wait.TotalSeconds));
        return new LimitException(ErrorCodes.RateLimited, $"Đăng nhập sai nhiều lần. Vui lòng thử lại sau {s} giây", 429, "login",
            options.CurrentValue.FailuresPerLoginIp, $"failures/{options.CurrentValue.LoginIpWindowSeconds}s", s);
    }

    public void Failed(string login, string ip)
    {
        foreach (var (key, limit, window) in Keys(login, ip)) rate.Record(key, limit, window);
    }

    /// <summary>Đăng nhập đúng: xoá số lần sai của cặp tên đăng nhập + IP này (bộ đếm theo tài khoản / IP giữ nguyên tới hết cửa sổ).</summary>
    public void Succeeded(string login, string ip) => rate.Clear($"authfail|li:{LoginKey(login)}|{ip}");
}
