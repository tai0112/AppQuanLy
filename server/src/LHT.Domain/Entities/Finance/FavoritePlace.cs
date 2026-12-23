using System.ComponentModel;
using LHT.Domain.Common;

namespace LHT.Domain.Entities;

/// <summary>
/// Nơi quen (bản đồ chi tiêu, Map V2b): địa điểm người dùng tự xác nhận, kèm tối đa 3 mẫu ghi nhanh. Đồng bộ qua /sync
/// (entity "favoritePlaces"). Tên trường JSON khớp app (lat / lng / radiusM / aliasesJson / templatesJson). Giao dịch KHÔNG tham chiếu
/// bảng này (giữ bản chụp tên + toạ độ lúc lưu) → xoá nơi quen không đụng lịch sử.
/// </summary>
[Description("Nơi quen trên bản đồ chi tiêu (địa điểm người dùng xác nhận + mẫu ghi nhanh)")]
public class FavoritePlace : OwnedEntity
{
    [Description("Tên nơi quen")]
    public string Name { get; set; } = null!;

    [Description("Vĩ độ (NULL = chỉ có tên)")]
    public double? Lat { get; set; }

    [Description("Kinh độ (NULL = chỉ có tên)")]
    public double? Lng { get; set; }

    [Description("Bán kính nhận diện (mét), 20–300")]
    public int RadiusM { get; set; } = 50;

    [Description("Tên biểu tượng")]
    public string Icon { get; set; } = "place";

    [Description("Màu ARGB (NULL = màu giao diện)")]
    public long? Color { get; set; }

    [Description("Danh mục mặc định khi ghi tại đây")]
    public Guid? CategoryId { get; set; }

    [Description("Tên nhạy cảm: ẩn tên khi bật chế độ riêng tư")]
    public bool Sensitive { get; set; }

    [Description("Đánh dấu yêu thích")]
    public bool Starred { get; set; }

    [Description("Tên cũ / bí danh (JSON mảng chuỗi) để khớp lịch sử giao dịch")]
    public string AliasesJson { get; set; } = "[]";

    [Description("Mẫu ghi nhanh (JSON mảng, tối đa 3: id, amount, currencyCode, categoryId, label)")]
    public string TemplatesJson { get; set; } = "[]";

    [Description("Phiên bản sửa: máy chủ tăng mỗi lần ghi; thiết bị gửi bản cũ hơn bị từ chối conflict")]
    public int Revision { get; set; }
}
