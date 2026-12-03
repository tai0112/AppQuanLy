using System.ComponentModel;
using LHT.Domain.Common;

namespace LHT.Domain.Entities;

[Description("Lịch sử thanh toán công nợ (thu nợ / trả nợ)")]
public class DebtPayment : OwnedEntity
{
    [Description("Khoản công nợ")]
    public Guid DebtId { get; set; }

    [Description("Số tiền thu / trả")]
    public decimal Amount { get; set; }

    [Description("Tài khoản nhận / trả tiền (NULL = không liên kết tài khoản)")]
    public Guid? AccountId { get; set; }

    [Description("Thời điểm thanh toán")]
    public DateTimeOffset OccurredAt { get; set; }

    [Description("Ghi chú")]
    public string? Note { get; set; }
}

