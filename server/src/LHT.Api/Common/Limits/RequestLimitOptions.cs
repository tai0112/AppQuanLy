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
    };
}

public sealed class RequestPolicyOptions
{
    /// <summary>Số request tối đa trong cửa sổ trượt <see cref="WindowSeconds"/> (0 = không giới hạn tần suất).</summary>
    public int PermitLimit { get; set; }
    public int WindowSeconds { get; set; } = 60;

    /// <summary>Số request đang xử lý cùng lúc tối đa của một tài khoản (0 = không giới hạn).</summary>
    public int ConcurrencyLimit { get; set; }

    /// <summary>Trần byte toàn bộ body, áp TRƯỚC khi đọc form / bind DTO / giải mã; kể cả request chunked không có Content-Length.</summary>
    public long MaxBodyBytes { get; set; }
}

public static class RequestPolicies
{
    public const string FilesUpload = "files.upload";
}

/// <summary>Bổ sung chính sách mặc định còn thiếu sau khi bind cấu hình.</summary>
public sealed class RequestLimitDefaults : IPostConfigureOptions<RequestLimitOptions>
{
    public void PostConfigure(string? name, RequestLimitOptions o)
    {
        o.Policies = new Dictionary<string, RequestPolicyOptions>(o.Policies ?? new(), StringComparer.OrdinalIgnoreCase);
        foreach (var (k, v) in RequestLimitOptions.Defaults)
            if (!o.Policies.ContainsKey(k))
                o.Policies[k] = new RequestPolicyOptions { PermitLimit = v.PermitLimit, WindowSeconds = v.WindowSeconds, ConcurrencyLimit = v.ConcurrencyLimit, MaxBodyBytes = v.MaxBodyBytes };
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
