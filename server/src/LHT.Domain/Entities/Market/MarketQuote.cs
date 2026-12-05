using System.ComponentModel;
using LHT.Domain.Common;

namespace LHT.Domain.Entities;

/// <summary>
/// Một lần quan sát giá thật của một mã theo một loại giá. Lịch sử chỉ thêm, không sửa:
/// giá không đổi thì không sinh thêm dòng (không tạo điểm giả); nguồn sửa giá thì thêm dòng mới.
/// </summary>
[Description("Thị trường: lịch sử giá đã quan sát (chỉ thêm, không sửa)")]
public class MarketQuote : BaseEntity
{
    [Description("Mã giá")]
    public Guid InstrumentId { get; set; }

    [Description("Loại giá: reference, buyCash, buyTransfer, buy, sell, retail")]
    public string Side { get; set; } = null!;

    [Description("Giá cho 1 đơn vị chuẩn hoá (không làm tròn theo số chữ số hiển thị)")]
    public decimal Value { get; set; }

    [Description("Thời điểm nguồn công bố (NULL = nguồn không ghi giờ)")]
    public DateTimeOffset? PublishedAt { get; set; }

    [Description("Thời điểm giá bắt đầu hiệu lực (NULL = ngay khi công bố)")]
    public DateTimeOffset? EffectiveAt { get; set; }

    [Description("Thời điểm máy chủ lấy được giá này lần đầu")]
    public DateTimeOffset ObservedAt { get; set; }

    [Description("Phiên bản công bố của nguồn (vd mốc cập nhật)")]
    public string? SourceRevision { get; set; }

    [Description("Độ tin cậy thời gian: published (nguồn có giờ) hoặc observed (chỉ biết lúc lấy)")]
    public string TimestampQuality { get; set; } = "observed";
}
