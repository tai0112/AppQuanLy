using System.ComponentModel;
using LHT.Domain.Common;

namespace LHT.Domain.Entities;

/// <summary>
/// Một mã giá công khai (ngoại tệ, sản phẩm vàng, loại nhiên liệu) của một nguồn. Dữ liệu DÙNG CHUNG cho mọi người dùng,
/// client chỉ đọc — không thuộc người dùng nào, không đi qua đồng bộ.
/// </summary>
[Description("Thị trường: mã giá công khai theo nguồn (ngoại tệ, vàng, nhiên liệu)")]
public class MarketInstrument : BaseEntity
{
    [Description("Định danh ổn định dùng ở API, vd fx:vcb:USD (không đổi khi tên hiển thị đổi)")]
    public string Key { get; set; } = null!;

    [Description("Nhóm: fx, gold, fuel")]
    public string Kind { get; set; } = null!;

    [Description("Mã nguồn: vcb, erapi…")]
    public string SourceKey { get; set; } = null!;

    [Description("Mã sản phẩm tại nguồn (USD, SJC_1L, RON95…)")]
    public string ProductCode { get; set; } = null!;

    [Description("Tên hiển thị")]
    public string Name { get; set; } = null!;

    [Description("Khu vực / vùng giá (nếu nguồn có)")]
    public string? RegionCode { get; set; }

    [Description("Đồng tiền của giá (VND)")]
    public string QuoteCurrency { get; set; } = null!;

    [Description("Đơn vị đã chuẩn hoá của giá: 1 USD, luong, chi, lit, kg")]
    public string Unit { get; set; } = null!;

    [Description("Số đơn vị gốc nguồn niêm yết (vd 100 JPY) — giá lưu đã chia về 1 đơn vị")]
    public decimal UnitFactor { get; set; } = 1;

    [Description("Còn được nguồn niêm yết")]
    public bool IsActive { get; set; } = true;
}
