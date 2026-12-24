namespace LHT.Api.Common;

/// <summary>
/// Cấu hình nhật ký API (mục "ApiLogs" trong appsettings, đọc nóng).
/// </summary>
public sealed class ApiLogOptions
{
    /// <summary>Giữ nhật ký API trong CSDL bao nhiêu ngày (1..365). Cũ hơn → job nền xoá dần.</summary>
    public int RetentionDays { get; set; } = 14;

    /// <summary>Bao lâu job dọn nhật ký chạy một lần (giờ, 1..168).</summary>
    public double CleanupIntervalHours { get; set; } = 6;

    /// <summary>Số dòng xoá mỗi lệnh (tránh giữ khoá bảng lâu / phình transaction log).</summary>
    public int DeleteBatchSize { get; set; } = 5000;

    /// <summary>
    /// Đường dẫn KHÔNG lưu nội dung yêu cầu / phản hồi (token đăng nhập, dữ liệu tài chính / sức khoẻ khi đồng bộ, tin nhắn…).
    /// Chỉ lưu thông tin chung (phương thức, mã trạng thái, thời gian, lỗi). So khớp theo tiền tố, không phân biệt hoa thường.
    /// </summary>
    public string[]? NoBodyPaths { get; set; }

    /// <summary>Mặc định khi cấu hình không khai báo NoBodyPaths (mảng cấu hình được NỐI vào giá trị khởi tạo nên không đặt sẵn ở trên).</summary>
    public static readonly string[] DefaultNoBodyPaths =
    [
        "/api/v1/auth",
        "/api/v1/me",
        "/api/v1/sync",
        "/api/v1/conversations",
        "/api/v1/posts",
        "/api/v1/devices",
        "/api/v1/files",
        "/api/v1/weather",
        "/api/v1/admin/data",
    ];

    /// <summary>
    /// Luôn không lưu nội dung, kể cả khi cấu hình máy chủ ghi đè NoBodyPaths: thời tiết (body là tọa độ người dùng),
    /// quản trị dữ liệu người dùng (body / phản hồi là dữ liệu tài chính của người khác; đã có nhật ký riêng NhatKyTruyCapDuLieu).
    /// </summary>
    /// Bài viết / bình luận / tin nhắn (P0.3): nội dung riêng tư của người dùng — không bao giờ lưu body, từ khoá tìm kiếm bị che.
    /// P1: thêm đăng nhập (mật khẩu / token), hồ sơ + tài chính cá nhân (/me: số tiền, ghi chú), đồng bộ, thiết bị (FCM token), tệp, lịch trình,
    /// nhắc nhở, bạn bè, thông báo — cấu hình ghi đè NoBodyPaths không mở lại được các đường dẫn này.
    public static readonly string[] AlwaysNoBodyPaths =
    [
        "/api/v1/weather", "/api/v1/admin/data", "/api/v1/posts", "/api/v1/conversations",
        "/api/v1/auth", "/api/v1/me", "/api/v1/sync", "/api/v1/devices", "/api/v1/files", "/api/v1/events", "/api/v1/reminders",
        "/api/v1/friends", "/api/v1/notifications",
        // Map V5 / V6: toạ độ người dùng chủ động chia sẻ (ghim, điểm hẹn, vị trí trực tiếp) — không bao giờ vào nhật ký
        "/api/v1/shared-places", "/api/v1/live-shares",
    ];

    /// <summary>Tham số query chứa nội dung người dùng gõ (từ khoá tìm kiếm) — giá trị được thay bằng "***" ở đường dẫn không lưu body.</summary>
    public static readonly string[] RedactedQueryKeys = ["q", "query", "search", "content"];

    /// <summary>Body JSON lớn hơn mức này (hoặc không khai Content-Length) không được đọc để ghi nhật ký (không đệm vượt trần của chính sách).</summary>
    public const long MaxLoggedRequestBytes = 64 * 1024;

    public IReadOnlyList<string> EffectiveNoBodyPaths => [.. NoBodyPaths is { Length: > 0 } p ? p : DefaultNoBodyPaths, .. AlwaysNoBodyPaths];

    public bool IsNoBody(string path)
    {
        foreach (var raw in EffectiveNoBodyPaths)
        {
            if (string.IsNullOrWhiteSpace(raw)) continue;
            var p = raw.TrimEnd('/');
            // Khớp theo đoạn đường dẫn: "/api/v1/me" khớp "/api/v1/me" và "/api/v1/me/..." nhưng không khớp "/api/v1/meXYZ".
            if (path.StartsWith(p, StringComparison.OrdinalIgnoreCase) && (path.Length == p.Length || path[p.Length] == '/')) return true;
        }
        return false;
    }
}
