using System.ComponentModel;
using LHT.Domain.Common;

namespace LHT.Domain.Entities;

[Description("Khoản công nợ (cho vay / đi vay)")]
public class Debt : OwnedEntity
{
    [Description("Hướng nợ: 1 = Cho vay (phải thu), 2 = Đi vay (phải trả)")]
    public byte Kind { get; set; }

    [Description("Tên người vay hoặc người cho vay")]
    public string Person { get; set; } = null!;

    [Description("Số tiền gốc")]
    public decimal Amount { get; set; }

    [Description("Mã tiền tệ (VND, USD...)")]
    public string CurrencyCode { get; set; } = null!;

    [Description("Tài khoản ảnh hưởng số dư khi giải ngân / nhận vay (NULL = chỉ theo dõi)")]
    public Guid? AccountId { get; set; }

    [Description("Thời điểm phát sinh khoản nợ")]
    public DateTimeOffset OccurredAt { get; set; }

    [Description("Ngày hẹn trả (tuỳ chọn)")]
    public DateOnly? DueDate { get; set; }

    [Description("Ghi chú")]
    public string? Note { get; set; }
}

