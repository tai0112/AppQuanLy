using System.ComponentModel;
using LHT.Domain.Common;

namespace LHT.Domain.Entities;

[Description("Lịch sử định giá tài sản / nghĩa vụ khác (mỗi lần cập nhật là một bản ghi riêng)")]
public class NetWorthValuation : OwnedEntity
{
    [Description("Tài sản / nghĩa vụ được định giá")]
    public Guid ItemId { get; set; }

    [Description("Giá trị tại ngày áp dụng")]
    public decimal Value { get; set; }

    [Description("Ngày áp dụng giá trị")]
    public DateOnly EffectiveDate { get; set; }

    [Description("Ghi chú")]
    public string? Note { get; set; }
}
