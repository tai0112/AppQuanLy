using System.ComponentModel;
using LHT.Domain.Common;

namespace LHT.Domain.Entities;

[Description("Hũ tiết kiệm")]
public class SavingsJar : OwnedEntity
{
    [Description("Tên hũ")]
    public string Name { get; set; } = null!;

    [Description("Tên icon")]
    public string? Icon { get; set; }

    [Description("Màu (hex)")]
    public string? Color { get; set; }

    [Description("Số tiền mục tiêu")]
    public decimal TargetAmount { get; set; }

    [Description("Mã tiền tệ")]
    public string CurrencyCode { get; set; } = null!;

    [Description("Hạn hoàn thành")]
    public DateOnly? Deadline { get; set; }

    [Description("Ảnh bìa (StoredFiles.Id)")]
    public Guid? CoverFileId { get; set; }

    [Description("Đã hoàn thành / đóng hũ")]
    public bool IsClosed { get; set; }

    [Description("Danh mục hũ (loại 5), null = chưa phân loại")]
    public Guid? CategoryId { get; set; }

    [Description("Ghi chú")]
    public string? Note { get; set; }

    [Description("Có kế hoạch sử dụng tiền (mục tiêu mua sắm / chi)")]
    public bool HasSpendingGoal { get; set; }

    [Description("Link sản phẩm (http/https)")]
    public string? ProductUrl { get; set; }

    [Description("Ưu tiên: 1 thấp, 2 bình thường, 3 cao")]
    public byte Priority { get; set; } = 2;

    [Description("Mức tích luỹ dự kiến mỗi tháng (chỉ là kế hoạch)")]
    public decimal? PlannedMonthlyAmount { get; set; }

    [Description("Bật nhắc tiến độ / hạn")]
    public bool RemindEnabled { get; set; }

    [Description("Thời điểm xác nhận hoàn thành mục tiêu")]
    public DateTimeOffset? CompletedAt { get; set; }

    [Description("Chi phí thực tế khi hoàn thành")]
    public decimal? ActualCost { get; set; }

    [Description("Nghiệp vụ chi thực hiện mục tiêu (liên kết lần rút hũ + giao dịch chi)")]
    public Guid? CompletionOperationId { get; set; }

    [Description("Phiên bản sửa phía máy chủ (web). Máy chủ tự tăng; thiết bị gửi bản cũ hơn bị từ chối conflict")]
    public int Revision { get; set; }
}
