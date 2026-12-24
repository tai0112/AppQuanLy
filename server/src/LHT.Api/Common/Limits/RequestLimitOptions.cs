using Microsoft.Extensions.Options;

namespace LHT.Api.Common.Limits;

/// <summary>
/// Chính sách giới hạn theo endpoint / thao tác (mục "RequestLimits:Policies:{tên}"). KHÔNG có một mức chung cho cả API:
/// endpoint không gắn <see cref="RequestPolicyAttribute"/> không bị chính sách nào ở đây áp vào.
/// Khoá theo User ID của phiên đã xác thực (claim "sub") → dùng chung cho mọi thiết bị / kết nối của một tài khoản.
/// Bộ đếm tần suất / đồng thời nằm trong RAM của TỪNG tiến trình: chạy N tiến trình (web garden / nhiều máy) thì mức thực tế ≤ N × mức cấu hình.
/// Hạn mức lưu trữ / ngày thì bền (SQL Server), không phụ thuộc số tiến trình.
/// </summary>
public sealed class RequestLimitOptions
{
    public const string Section = "RequestLimits";

    public Dictionary<string, RequestPolicyOptions> Policies { get; set; } = new(StringComparer.OrdinalIgnoreCase);

    /// <summary>Mặc định trong mã (cấu hình chỉ cần ghi đè phần khác). Tên chính sách là hợp đồng ổn định với tài liệu hạ tầng.</summary>
    public static IReadOnlyDictionary<string, RequestPolicyOptions> Defaults { get; } = new Dictionary<string, RequestPolicyOptions>(StringComparer.OrdinalIgnoreCase)
    {
        // P0.2: 1 ảnh / request, 6 MiB toàn request (5 MiB ảnh + chỗ cho multipart), 20 lượt / phút, 3 đang xử lý
        [RequestPolicies.FilesUpload] = new() { PermitLimit = 20, WindowSeconds = 60, ConcurrencyLimit = 3, MaxBodyBytes = 6 * 1024 * 1024 },
        // P0.3: đăng + sửa bài dùng CHUNG 5 lượt / phút, JSON ≤ 128 KiB
        [RequestPolicies.PostsWrite] = new() { PermitLimit = 5, WindowSeconds = 60, ConcurrencyLimit = 2, MaxBodyBytes = 128 * 1024 },
        // Bình luận (gồm cả sửa nếu sau này có): 20 / phút; 1.000 ký tự ≤ 12 KiB kể cả JSON escape \uXXXX → trần 16 KiB
        [RequestPolicies.CommentsWrite] = new() { PermitLimit = 20, WindowSeconds = 60, ConcurrencyLimit = 2, MaxBodyBytes = 16 * 1024 },
        // Gửi tin (văn bản, ảnh, trả lời, chuyển tiếp): 60 / phút VÀ 5 / giây, JSON ≤ 32 KiB
        [RequestPolicies.ChatSend] = new() { PermitLimit = 60, WindowSeconds = 60, BurstLimit = 5, BurstWindowSeconds = 1, ConcurrencyLimit = 4, MaxBodyBytes = 32 * 1024 },
        // Chuyển tiếp: thêm 10 / phút (áp sau khi đọc body, vẫn tính vào chat.send)
        [RequestPolicies.ChatForward] = new() { PermitLimit = 10, WindowSeconds = 60, MaxBodyBytes = 32 * 1024 },
        // Cảm xúc (bài viết + tin nhắn, dùng chung): 30 / phút
        [RequestPolicies.Reactions] = new() { PermitLimit = 30, WindowSeconds = 60, ConcurrencyLimit = 2, MaxBodyBytes = 4 * 1024 },
        // SignalR /hubs/chat: "đang gõ" 2 / giây (vượt → bỏ lặng lẽ, không ngắt kết nối); vào phòng 60 / phút
        [RequestPolicies.ChatTyping] = new() { PermitLimit = 2, WindowSeconds = 1, MaxBodyBytes = 4 * 1024 },
        [RequestPolicies.ChatJoin] = new() { PermitLimit = 60, WindowSeconds = 60, MaxBodyBytes = 4 * 1024 },
        // ── P1: API ẩn danh — khoá theo IP (sau ForwardedHeaders tin cậy, xem Network:TrustedProxies). Rộng cho NAT / CGNAT di động;
        // chặn dò mật khẩu nằm ở AuthLimits (số lần SAI), không ở đây.
        [RequestPolicies.AuthLogin] = new() { PermitLimit = 60, WindowSeconds = 60, ConcurrencyLimit = 10, MaxBodyBytes = 8 * 1024 },
        [RequestPolicies.AuthRegister] = new() { PermitLimit = 20, WindowSeconds = 3600, BurstLimit = 5, BurstWindowSeconds = 60, ConcurrencyLimit = 3, MaxBodyBytes = 8 * 1024 },
        [RequestPolicies.AuthSession] = new() { PermitLimit = 300, WindowSeconds = 60, ConcurrencyLimit = 20, MaxBodyBytes = 4 * 1024 },
        // ── P1: hồ sơ / bạn bè / nhóm (theo tài khoản). Hạn mức NGÀY (30 lời mời, 10 nhóm) đếm bền trong SQL Server.
        [RequestPolicies.ProfileWrite] = new() { PermitLimit = 20, WindowSeconds = 60, ConcurrencyLimit = 2, MaxBodyBytes = 16 * 1024 },
        [RequestPolicies.SocialInvite] = new() { PermitLimit = 20, WindowSeconds = 60, ConcurrencyLimit = 2, MaxBodyBytes = 4 * 1024 },
        [RequestPolicies.GroupsWrite] = new() { PermitLimit = 20, WindowSeconds = 60, ConcurrencyLimit = 2, MaxBodyBytes = 32 * 1024 },
        // ── P1: đồng bộ / báo cáo. App gửi lô 200 bản ghi; trần 8 MiB / lô, 500 bản ghi (SyncLimits).
        [RequestPolicies.SyncPush] = new() { PermitLimit = 120, WindowSeconds = 60, ConcurrencyLimit = 2, MaxBodyBytes = 8 * 1024 * 1024 },
        [RequestPolicies.SyncPull] = new() { PermitLimit = 60, WindowSeconds = 60, ConcurrencyLimit = 2, MaxBodyBytes = 4 * 1024 },
        [RequestPolicies.ReportsRead] = new() { PermitLimit = 120, WindowSeconds = 60, ConcurrencyLimit = 4, MaxBodyBytes = 4 * 1024 },
        // ── P1: ghi tài chính từ web (giao dịch / hũ / ngân sách)
        [RequestPolicies.FinanceWrite] = new() { PermitLimit = 60, WindowSeconds = 60, ConcurrencyLimit = 2, MaxBodyBytes = 64 * 1024 },
        // ── Map V6: chia sẻ vị trí trực tiếp. Bắt đầu 10 / phút; điểm + tạm dừng 30 / phút và 3 / giây (app gửi ≥ 15 giây / lần), body ≤ 4 KiB.
        [RequestPolicies.LiveWrite] = new() { PermitLimit = 10, WindowSeconds = 60, ConcurrencyLimit = 2, MaxBodyBytes = 16 * 1024 },
        [RequestPolicies.LivePoint] = new() { PermitLimit = 30, WindowSeconds = 60, BurstLimit = 3, BurstWindowSeconds = 1, ConcurrencyLimit = 2, MaxBodyBytes = 4 * 1024 },
    };
}

public sealed class RequestPolicyOptions
{
    /// <summary>Số request tối đa trong cửa sổ trượt <see cref="WindowSeconds"/> (0 = không giới hạn tần suất).</summary>
    public int PermitLimit { get; set; }
    public int WindowSeconds { get; set; } = 60;

    /// <summary>Cửa sổ thứ hai (ngắn, chống dồn dập) — vd 5 / 1 giây cho gửi tin. 0 = tắt. Cả hai cửa sổ phải còn chỗ thì lượt mới được tính.</summary>
    public int BurstLimit { get; set; }
    public int BurstWindowSeconds { get; set; } = 1;

    /// <summary>Số request đang xử lý cùng lúc tối đa của một tài khoản (0 = không giới hạn).</summary>
    public int ConcurrencyLimit { get; set; }

    /// <summary>Trần byte toàn bộ body, áp TRƯỚC khi đọc form / bind DTO / giải mã; kể cả request chunked không có Content-Length.</summary>
    public long MaxBodyBytes { get; set; }
}

public static class RequestPolicies
{
    public const string FilesUpload = "files.upload";
    public const string PostsWrite = "posts.write";
    public const string CommentsWrite = "comments.write";
    public const string ChatSend = "chat.send";
    public const string ChatForward = "chat.forward";
    public const string Reactions = "reactions";
    public const string ChatTyping = "chat.typing";
    public const string ChatJoin = "chat.join";
    public const string AuthLogin = "auth.login";
    public const string AuthRegister = "auth.register";
    public const string AuthSession = "auth.session";
    public const string ProfileWrite = "profile.write";
    public const string SocialInvite = "social.invite";
    public const string GroupsWrite = "groups.write";
    public const string SyncPush = "sync.push";
    public const string SyncPull = "sync.pull";
    public const string ReportsRead = "reports.read";
    public const string FinanceWrite = "finance.write";
    public const string LiveWrite = "live.write";
    public const string LivePoint = "live.point";
}

/// <summary>Bổ sung chính sách mặc định còn thiếu sau khi bind cấu hình.</summary>
public sealed class RequestLimitDefaults : IPostConfigureOptions<RequestLimitOptions>
{
    public void PostConfigure(string? name, RequestLimitOptions o)
    {
        o.Policies = new Dictionary<string, RequestPolicyOptions>(o.Policies ?? new(), StringComparer.OrdinalIgnoreCase);
        foreach (var (k, v) in RequestLimitOptions.Defaults)
            if (!o.Policies.ContainsKey(k))
                o.Policies[k] = new RequestPolicyOptions
                {
                    PermitLimit = v.PermitLimit, WindowSeconds = v.WindowSeconds, BurstLimit = v.BurstLimit, BurstWindowSeconds = v.BurstWindowSeconds,
                    ConcurrencyLimit = v.ConcurrencyLimit, MaxBodyBytes = v.MaxBodyBytes,
                };
    }
}

public sealed class RequestLimitOptionsValidator : IValidateOptions<RequestLimitOptions>
{
    public ValidateOptionsResult Validate(string? name, RequestLimitOptions o)
    {
        var e = new List<string>();
        foreach (var k in RequestLimitOptions.Defaults.Keys)
            if (!o.Policies.ContainsKey(k)) e.Add($"RequestLimits:Policies thiếu chính sách {k}");
        foreach (var (k, p) in o.Policies)
        {
            if (p is null) { e.Add($"RequestLimits:Policies:{k} rỗng"); continue; }
            if (p.PermitLimit is < 0 or > 100_000) e.Add($"RequestLimits:Policies:{k}:PermitLimit phải trong [0, 100000]");
            if (p.WindowSeconds is < 1 or > 86_400) e.Add($"RequestLimits:Policies:{k}:WindowSeconds phải trong [1, 86400]");
            if (p.BurstLimit is < 0 or > 100_000) e.Add($"RequestLimits:Policies:{k}:BurstLimit phải trong [0, 100000]");
            if (p.BurstWindowSeconds is < 1 or > 86_400) e.Add($"RequestLimits:Policies:{k}:BurstWindowSeconds phải trong [1, 86400]");
            if (p.ConcurrencyLimit is < 0 or > 1_000) e.Add($"RequestLimits:Policies:{k}:ConcurrencyLimit phải trong [0, 1000]");
            if (p.MaxBodyBytes is < 1024 or > 1024L * 1024 * 1024) e.Add($"RequestLimits:Policies:{k}:MaxBodyBytes phải trong [1 KiB, 1 GiB]");
        }
        return e.Count == 0 ? ValidateOptionsResult.Success : ValidateOptionsResult.Fail(e);
    }
}

/// <summary>Gắn chính sách giới hạn cho một action. Tên phải có trong RequestLimits:Policies (kiểm tra khi khởi động).</summary>
[AttributeUsage(AttributeTargets.Method | AttributeTargets.Class)]
public sealed class RequestPolicyAttribute(string name) : Attribute
{
    public string Name { get; } = name;
}

/// <summary>
/// Không để MVC đọc / đệm form trước action (các value provider form đọc toàn bộ multipart ngay khi bind bất kỳ tham số nào).
/// Dùng cho action tự đọc multipart theo luồng.
/// </summary>
[AttributeUsage(AttributeTargets.Method | AttributeTargets.Class)]
public sealed class DisableFormValueModelBindingAttribute : Attribute, Microsoft.AspNetCore.Mvc.Filters.IResourceFilter
{
    public void OnResourceExecuting(Microsoft.AspNetCore.Mvc.Filters.ResourceExecutingContext context)
    {
        var f = context.ValueProviderFactories;
        for (var i = f.Count - 1; i >= 0; i--)
            if (f[i] is Microsoft.AspNetCore.Mvc.ModelBinding.FormValueProviderFactory
                or Microsoft.AspNetCore.Mvc.ModelBinding.FormFileValueProviderFactory
                or Microsoft.AspNetCore.Mvc.ModelBinding.JQueryFormValueProviderFactory)
                f.RemoveAt(i);
    }

    public void OnResourceExecuted(Microsoft.AspNetCore.Mvc.Filters.ResourceExecutedContext context) { }
}
