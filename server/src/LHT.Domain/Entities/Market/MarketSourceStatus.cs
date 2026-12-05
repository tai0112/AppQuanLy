using System.ComponentModel;
using LHT.Domain.Common;

namespace LHT.Domain.Entities;

/// <summary>Tình trạng lấy giá của từng nguồn — để hiện "cập nhật lúc", dữ liệu cũ và giãn lịch khi nguồn lỗi.</summary>
[Description("Thị trường: tình trạng từng nguồn giá")]
public class MarketSourceStatus : BaseEntity
{
    [Description("Mã nguồn: vcb, erapi…")]
    public string SourceKey { get; set; } = null!;

    [Description("Lần thử lấy gần nhất")]
    public DateTimeOffset? LastAttemptAt { get; set; }

    [Description("Lần lấy thành công gần nhất")]
    public DateTimeOffset? LastSuccessAt { get; set; }

    [Description("Thời điểm công bố mới nhất của nguồn (nếu nguồn có)")]
    public DateTimeOffset? LastPublishedAt { get; set; }

    [Description("ok, error")]
    public string Status { get; set; } = "ok";

    [Description("Mã lỗi đã làm sạch (không chứa nội dung trả về)")]
    public string? ErrorCode { get; set; }

    [Description("Không gọi lại nguồn trước thời điểm này (Retry-After / giãn cách khi lỗi)")]
    public DateTimeOffset? RetryAfter { get; set; }

    [Description("Số lần lỗi liên tiếp")]
    public int ConsecutiveFailures { get; set; }
}
