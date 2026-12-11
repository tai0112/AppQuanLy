namespace LHT.Application.Common;

/// <summary>
/// Không lấy được khoá ứng dụng (sp_getapplock) → thao tác cần khoá KHÔNG được chạy.
/// Hết thời gian chờ (-1) / bị chọn làm nạn nhân deadlock (-3) / bị huỷ (-2, không do client): máy chủ đang bận,
/// trả 503 + Retry-After để app thử lại sau (dữ liệu chưa ghi gì, gửi lại an toàn).
/// </summary>
public sealed class AppLockException(string resource, int result)
    : AppException(ErrorCodes.Busy, "Máy chủ đang bận xử lý thao tác khác của bạn, vui lòng thử lại sau giây lát", 503)
{
    /// <summary>Tài nguyên khoá (VD jar:{userId}).</summary>
    public string Resource { get; } = resource;

    /// <summary>Mã trả về của sp_getapplock: -1 hết giờ chờ, -2 bị huỷ, -3 deadlock.</summary>
    public int LockResult { get; } = result;

    /// <summary>Gợi ý số giây chờ trước khi thử lại (header Retry-After).</summary>
    public int RetryAfterSeconds => LockResult == -3 ? 1 : 3;
}
