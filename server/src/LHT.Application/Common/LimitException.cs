namespace LHT.Application.Common;

/// <summary>
/// Lỗi giới hạn tài nguyên (byte, định dạng, tần suất, đồng thời, hạn mức). Vẫn là <see cref="AppException"/> → giữ hợp đồng ApiResponse.
/// Details là từ điển CÓ THỨ TỰ: khoá đầu tiên = tên trường → câu báo lỗi (app Flutter hiện lấy giá trị đầu tiên làm thông điệp),
/// sau đó field / limit / unit / retryAfterSeconds / retryable cho client mới. Không bao giờ chứa stack trace hay đường dẫn lưu trữ.
/// </summary>
public sealed class LimitException : AppException
{
    public LimitException(string code, string message, int statusCode, string? field = null, long? limit = null, string? unit = null,
        int? retryAfterSeconds = null, bool? retryable = null)
        : base(code, message, statusCode, BuildDetails(message, field, limit, unit, retryAfterSeconds, retryable ?? IsRetryableStatus(statusCode)))
    {
        Field = field;
        Limit = limit;
        RetryAfterSeconds = retryAfterSeconds;
    }

    public string? Field { get; }
    public long? Limit { get; }

    /// <summary>Giây chờ trước khi thử lại (header Retry-After) — chỉ đặt cho 429 / 503.</summary>
    public int? RetryAfterSeconds { get; }

    public static bool IsRetryableStatus(int status) => status is 429 or 503;

    private static Dictionary<string, object?> BuildDetails(string message, string? field, long? limit, string? unit, int? retryAfter, bool retryable)
    {
        var d = new Dictionary<string, object?> { [field ?? "request"] = message };
        if (field is not null) d["field"] = field;
        if (limit is not null) d["limit"] = limit;
        if (unit is not null) d["unit"] = unit;
        if (retryAfter is not null) d["retryAfterSeconds"] = retryAfter;
        d["retryable"] = retryable;
        return d;
    }
}
