using System.Collections.Concurrent;
using System.Text.RegularExpressions;
using LHT.Api.Common.Limits;
using LHT.Application.Features.Files.Uploads;

namespace LHT.Api.Common.Ops;

/// <summary>
/// Đếm yêu cầu bị từ chối (413 / 415 / 422 / 429 / 503) theo ngày VN × mã HTTP × mã lỗi × nhóm chức năng — trong RAM, OpsWorker
/// cộng dồn vào bảng ThongKeTuChoi mỗi 30 giây (nhiều tiến trình cộng vào cùng dòng → đúng tổng). Chỉ đếm, không giữ nội dung / người dùng.
/// </summary>
public sealed class RejectionCounter
{
    public const string CodeItemKey = "LHT.ErrorCode";
    public static readonly int[] TrackedStatuses = [413, 415, 422, 429, 503];

    public readonly record struct Key(int DayKey, int Status, string Code, string Area);

    private ConcurrentDictionary<Key, long> _counts = new();

    /// <summary>Ghi mã lỗi ổn định vào HttpContext để nhật ký / bộ đếm biết lý do (ExceptionMiddleware, RequestLimitMiddleware, factory 422/413).</summary>
    public static void Mark(HttpContext context, string code) => context.Items[CodeItemKey] = code;

    public static string? CodeOf(HttpContext context) => context.Items[CodeItemKey] as string;

    public void Count(HttpContext context, int status, DateTimeOffset now)
    {
        if (Array.IndexOf(TrackedStatuses, status) < 0) return;
        var code = Clip(CodeOf(context) ?? $"HTTP_{status}", 64);
        var key = new Key(StorageQuotaService.VnDayKey(now), status, code, Clip(AreaOf(context), 64));
        _counts.AddOrUpdate(key, 1, (_, v) => v + 1);
    }

    /// <summary>Lấy và xoá số đếm hiện có (gọi trước khi ghi CSDL; ghi lỗi → <see cref="Restore"/>).</summary>
    public IReadOnlyDictionary<Key, long> Drain()
    {
        var old = Interlocked.Exchange(ref _counts, new ConcurrentDictionary<Key, long>());
        return old;
    }

    public void Restore(IEnumerable<KeyValuePair<Key, long>> items)
    {
        foreach (var (k, v) in items) _counts.AddOrUpdate(k, v, (_, cur) => cur + v);
    }

    private static readonly Regex Segment = new("^[a-z][a-z0-9-]{0,30}$", RegexOptions.Compiled | RegexOptions.CultureInvariant);

    /// <summary>Nhóm = tên chính sách giới hạn của endpoint; không có → đoạn đường dẫn đầu sau /api/v1 (không bao giờ là Id / nội dung).</summary>
    public static string AreaOf(HttpContext context)
    {
        if (context.GetEndpoint()?.Metadata.GetMetadata<RequestPolicyAttribute>()?.Name is { } policy) return policy;
        var parts = (context.Request.Path.Value ?? "").Split('/', StringSplitOptions.RemoveEmptyEntries);
        var i = parts.Length > 1 && parts[0] == "api" ? (parts[1].StartsWith('v') ? 2 : 1) : 0;
        if (i >= parts.Length) return "other";
        var seg = parts[i].ToLowerInvariant();
        if (seg == "me" && i + 1 < parts.Length && Segment.IsMatch(parts[i + 1].ToLowerInvariant())) seg = "me." + parts[i + 1].ToLowerInvariant();
        return Segment.IsMatch(seg.Split('.')[0]) ? seg : "other";
    }

    private static string Clip(string s, int max) => s.Length <= max ? s : s[..max];
}

/// <summary>Mã tương quan: nhận X-Correlation-Id hợp lệ (1–64 ký tự [A-Za-z0-9._-]) hoặc sinh mới; trả lại ở header phản hồi.</summary>
public static class Correlation
{
    public const string Header = "X-Correlation-Id";
    public const string ItemKey = "LHT.CorrelationId";
    private static readonly Regex Valid = new("^[A-Za-z0-9._-]{1,64}$", RegexOptions.Compiled | RegexOptions.CultureInvariant);

    public static bool IsValid(string? value) => value is not null && Valid.IsMatch(value);

    public static string Ensure(HttpContext context)
    {
        if (context.Items[ItemKey] is string existing) return existing;
        var incoming = context.Request.Headers[Header].ToString();
        var id = IsValid(incoming) ? incoming : Guid.NewGuid().ToString("N");
        context.Items[ItemKey] = id;
        context.Response.OnStarting(() =>
        {
            context.Response.Headers[Header] = id;
            return Task.CompletedTask;
        });
        return id;
    }
}
