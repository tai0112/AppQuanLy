using System.ComponentModel;
using LHT.Domain.Common;

namespace LHT.Domain.Entities;

/// <summary>
/// Chuyến đi (bản đồ chi tiêu, Map V4): tên, khoảng ngày, ngân sách, danh sách ID giao dịch người dùng chọn. Chỉ LIÊN KẾT theo ID —
/// không sao chép, không tạo giao dịch; xoá chuyến đi không đụng tới giao dịch. "Đã ghé" do người dùng tự đánh dấu (không suy từ giao dịch).
/// Đồng bộ qua /sync (entity "trips"), tên trường JSON khớp app.
/// </summary>
[Description("Chuyến đi trên bản đồ chi tiêu (liên kết ID giao dịch, ngân sách, nơi người dùng đánh dấu đã ghé)")]
public class Trip : OwnedEntity
{
    [Description("Tên chuyến đi")]
    public string Name { get; set; } = null!;

    [Description("Ngày bắt đầu (theo giờ máy người dùng)")]
    public DateOnly StartDate { get; set; }

    [Description("Ngày kết thúc (gồm cả ngày này)")]
    public DateOnly EndDate { get; set; }

    [Description("Ngân sách cả chuyến (NULL = không đặt)")]
    public decimal? Budget { get; set; }

    [Description("Ngân sách mỗi ngày (NULL = chia đều ngân sách cả chuyến)")]
    public decimal? DailyBudget { get; set; }

    [Description("Mã tiền tệ của ngân sách và tổng chuyến đi")]
    public string CurrencyCode { get; set; } = "VND";

    [Description("ID giao dịch thuộc chuyến (JSON mảng GUID) — chỉ liên kết, không sao chép")]
    public string TxIdsJson { get; set; } = "[]";

    [Description("ID giao dịch người dùng đã bỏ khỏi gợi ý (JSON mảng GUID)")]
    public string ExcludedIdsJson { get; set; } = "[]";

    [Description("ID giao dịch đặt trước / mua online (JSON mảng GUID) — không tính là nơi đã đến")]
    public string RemoteIdsJson { get; set; } = "[]";

    [Description("Nơi người dùng tự đánh dấu đã ghé (JSON mảng: id, name, lat, lng, day)")]
    public string VisitsJson { get; set; } = "[]";

    [Description("Vùng dùng để gợi ý giao dịch (JSON hình vùng V3; NULL = không giới hạn vùng)")]
    public string? RegionJson { get; set; }

    [Description("Phiên bản sửa: máy chủ tăng mỗi lần ghi; thiết bị gửi bản cũ hơn bị từ chối conflict")]
    public int Revision { get; set; }
}
