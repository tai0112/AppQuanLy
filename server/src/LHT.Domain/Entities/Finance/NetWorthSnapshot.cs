using System.ComponentModel;
using LHT.Domain.Common;

namespace LHT.Domain.Entities;

[Description("Mốc tài sản ròng theo ngày (app ghi khi được mở) để vẽ lịch sử")]
public class NetWorthSnapshot : OwnedEntity
{
    [Description("Ngày của mốc (ngày địa phương)")]
    public DateOnly SnapshotDate { get; set; }

    [Description("Tiền cơ sở lúc ghi")]
    public string BaseCurrency { get; set; } = null!;

    [Description("Tổng tài sản")]
    public decimal Assets { get; set; }

    [Description("Tổng nợ phải trả")]
    public decimal Liabilities { get; set; }

    [Description("Tài sản ròng = tài sản − nợ")]
    public decimal NetWorth { get; set; }

    [Description("Tổng theo nhóm (JSON)")]
    public string? BreakdownJson { get; set; }

    [Description("Đủ tỷ giá cho mọi khoản")]
    public bool IsComplete { get; set; } = true;

    [Description("Các loại tiền thiếu tỷ giá")]
    public string? MissingCurrencies { get; set; }

    [Description("Phiên bản công thức tính")]
    public int FormulaVersion { get; set; } = 1;
}
