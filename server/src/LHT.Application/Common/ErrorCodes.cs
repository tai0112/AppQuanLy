namespace LHT.Application.Common;

/// <summary>Danh sách mã lỗi dùng chung giữa server và app.</summary>
public static class ErrorCodes
{
    public const string Internal = "INTERNAL_ERROR";
    public const string Validation = "VALIDATION_ERROR";
    public const string NotFound = "NOT_FOUND";
    public const string Unauthorized = "UNAUTHORIZED";
    public const string Forbidden = "FORBIDDEN";
    public const string Conflict = "CONFLICT";
    /// <summary>Tạm thời không xử lý được (VD không lấy được khoá) — thử lại sau, dữ liệu chưa bị ghi.</summary>
    public const string Busy = "BUSY";

    // ── Giới hạn tài nguyên (P0.1 / P0.2). Mã ổn định cho client; xem docs/security/HANDOVER.md.
    /// <summary>413 — toàn bộ request vượt trần byte của endpoint (kể cả request chunked không có Content-Length).</summary>
    public const string PayloadTooLarge = "PAYLOAD_TOO_LARGE";
    /// <summary>413 — một tệp vượt trần byte cho ảnh mới.</summary>
    public const string FileTooLarge = "FILE_TOO_LARGE";
    /// <summary>415 — kiểu nội dung / định dạng ảnh không hỗ trợ.</summary>
    public const string UnsupportedMediaType = "UNSUPPORTED_MEDIA_TYPE";
    /// <summary>422 — tệp hỏng, không giải mã được hoặc chữ ký không khớp định dạng thật.</summary>
    public const string FileInvalid = "FILE_INVALID";
    /// <summary>422 — ảnh vượt trần kích thước / điểm ảnh / số khung / thời gian xử lý.</summary>
    public const string ImageTooComplex = "IMAGE_TOO_COMPLEX";
    /// <summary>422 — quá số tệp cho phép trong một request.</summary>
    public const string TooManyFiles = "TOO_MANY_FILES";
    /// <summary>422 — hết dung lượng lưu trữ cá nhân (chỉ gửi lại sau khi giải phóng chỗ).</summary>
    public const string StorageQuotaExceeded = "STORAGE_QUOTA_EXCEEDED";
    /// <summary>429 — hết hạn mức ảnh / byte trong ngày Việt Nam; Retry-After = tới 0 giờ ngày sau.</summary>
    public const string DailyQuotaExceeded = "DAILY_QUOTA_EXCEEDED";
    /// <summary>429 — gửi quá nhanh (cửa sổ trượt theo tài khoản).</summary>
    public const string RateLimited = "RATE_LIMITED";
    /// <summary>429 — quá số thao tác đang xử lý đồng thời của tài khoản.</summary>
    public const string TooManyConcurrent = "TOO_MANY_CONCURRENT";
    /// <summary>429 — cùng Id tệp đang được tải lên ở request khác; gửi lại sau sẽ nhận kết quả cũ.</summary>
    public const string UploadInProgress = "UPLOAD_IN_PROGRESS";
    /// <summary>503 — kho lưu / vùng tạm / số dư hạn mức tạm thời không xác định → tạm dừng ghi, đọc vẫn chạy.</summary>
    public const string StorageUnavailable = "STORAGE_UNAVAILABLE";

    // ── Nội dung (P0.3). Xem docs/security/HANDOVER.md mục P0.3.
    /// <summary>422 — văn bản vượt số ký tự hiển thị (grapheme cluster) cho phép; details.field = tên trường.</summary>
    public const string ContentTooLong = "CONTENT_TOO_LONG";
    /// <summary>422 — danh sách đầu vào (người xem, gắn thẻ…) vượt số phần tử cho phép, tính cả Id trùng.</summary>
    public const string TooManyItems = "TOO_MANY_ITEMS";
    /// <summary>422 — ảnh đính kèm không tồn tại / không thuộc người gửi / đã xoá (không phân biệt để không lộ ảnh của người khác).</summary>
    public const string AttachmentInvalid = "ATTACHMENT_INVALID";
    /// <summary>422 — tổng dung lượng ảnh của một bài vượt trần (tính từ dung lượng đã lưu trong CSDL).</summary>
    public const string AttachmentsTooLarge = "ATTACHMENTS_TOO_LARGE";

    // ── P1. Xem docs/security/HANDOVER.md mục P1.
    /// <summary>422 — số tiền ngoài biên / sai độ chính xác / sai dấu theo nghiệp vụ (details.field = trường).</summary>
    public const string AmountInvalid = "AMOUNT_INVALID";
    /// <summary>429 — hết hạn mức thao tác trong ngày Việt Nam (lời mời kết bạn, tạo nhóm…); Retry-After = tới 0 giờ ngày sau.</summary>
    public const string DailyLimitExceeded = "DAILY_LIMIT_EXCEEDED";
    /// <summary>503 — quản trị tạm dừng nhận ảnh mới (có thời hạn); Retry-After = tới lúc mở lại. Đọc ảnh vẫn chạy.</summary>
    public const string UploadsPaused = "UPLOADS_PAUSED";
    /// <summary>503 — dịch vụ phụ thuộc (thời tiết, push…) đang lỗi liên tiếp, máy chủ tạm ngắt gọi; Retry-After = tới lần thử lại.</summary>
    public const string DependencyUnavailable = "DEPENDENCY_UNAVAILABLE";
    /// <summary>422 — ngưỡng quản trị ngoài biên cho phép / khoá không được phép sửa.</summary>
    public const string SettingInvalid = "SETTING_INVALID";
    /// <summary>410 — phiên chia sẻ vị trí đã dừng / hết hạn / mất quyền gửi: app dừng lấy vị trí ngay, không gửi lại.</summary>
    public const string LiveShareEnded = "LIVE_SHARE_ENDED";
    /// <summary>403 — máy chủ đang tắt chia sẻ vị trí trực tiếp (LiveShare:Enabled = false).</summary>
    public const string LiveShareDisabled = "LIVE_SHARE_DISABLED";
}
