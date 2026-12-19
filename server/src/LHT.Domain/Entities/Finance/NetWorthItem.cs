using System.ComponentModel;
using LHT.Domain.Common;

namespace LHT.Domain.Entities;

[Description("Tài sản / nghĩa vụ khác nhập tay cho tài sản ròng (vàng, xe, nhà, trả góp...)")]
public class NetWorthItem : OwnedEntity
{
    [Description("1 = Tài sản, 2 = Nghĩa vụ (nợ)")]
    public byte Kind { get; set; }

    [Description("Nhóm: tài sản 1 vàng, 2 xe, 3 bất động sản, 4 đầu tư, 5 tiền chưa theo dõi, 9 khác; nghĩa vụ 11 trả góp, 12 vay ngoài app, 19 khác")]
    public byte Group { get; set; }

    [Description("Tên tài sản / nghĩa vụ")]
    public string Name { get; set; } = null!;

    [Description("Mã tiền tệ")]
    public string CurrencyCode { get; set; } = null!;

    [Description("Giá trị ban đầu (dùng khi chưa có lần định giá nào)")]
    public decimal? InitialValue { get; set; }

    [Description("Có tính vào tài sản ròng không")]
    public bool IncludeInTotal { get; set; } = true;

    [Description("Đã lưu trữ")]
    public bool IsArchived { get; set; }

    [Description("Biểu tượng")]
    public string? Icon { get; set; }

    [Description("Màu")]
    public string? Color { get; set; }

    [Description("Thứ tự hiển thị")]
    public int SortOrder { get; set; }

    [Description("Ghi chú")]
    public string? Note { get; set; }

    // ── Giá vốn lô vàng (tách khỏi InitialValue / định giá; NULL = chưa có giá mua, không coi là 0) ──

    [Description("Giá vốn: tổng tiền thực trả cho lô (đã gồm phí), NULL = chưa có giá mua")]
    public decimal? CostTotal { get; set; }

    [Description("Khối lượng đã mua của lô")]
    public decimal? CostQuantity { get; set; }

    [Description("Đơn vị khối lượng: luong / chi / g")]
    public string? CostUnit { get; set; }

    [Description("Cách nhập giá vốn: total = tổng hoá đơn, unit = đơn giá + phí")]
    public string? CostMode { get; set; }

    [Description("Đơn giá mua (khi nhập theo đơn giá)")]
    public decimal? CostUnitPrice { get; set; }

    [Description("Đơn vị của đơn giá mua: luong / chi / g")]
    public string? CostPriceUnit { get; set; }

    [Description("Tiền công / phí mua chưa nằm trong đơn giá")]
    public decimal? CostFee { get; set; }

    [Description("Mã tiền tệ của giá vốn")]
    public string? CostCurrency { get; set; }

    [Description("Ngày mua (nếu biết)")]
    public DateOnly? PurchaseDate { get; set; }
}
