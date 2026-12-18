using System.ComponentModel;
using LHT.Domain.Common;

namespace LHT.Domain.Entities;

/// <summary>
/// Phiên quản trị viên truy cập dữ liệu của MỘT người dùng (ngắn hạn, ràng buộc người thực hiện + chủ dữ liệu + phân hệ + lý do).
/// Không phải bảng đồng bộ, không cấp token của người khác. Mỗi yêu cầu dữ liệu vẫn kiểm tra lại quyền.
/// </summary>
[Description("Phiên truy cập dữ liệu người dùng của quản trị viên")]
public class DataAccessSession : BaseEntity
{
    [Description("Quản trị viên thực hiện")]
    public Guid ActorUserId { get; set; }

    [Description("Chủ dữ liệu")]
    public Guid OwnerUserId { get; set; }

    [Description("Phân hệ dữ liệu: finance")]
    public string Module { get; set; } = "finance";

    [Description("Chế độ: view (chỉ xem) / edit (xem và sửa)")]
    public string Mode { get; set; } = "view";

    [Description("Mục đích truy cập")]
    public string Reason { get; set; } = "";

    [Description("Hết hạn lúc (UTC)")]
    public DateTimeOffset ExpiresAt { get; set; }

    [Description("Đóng / thu hồi lúc (UTC)")]
    public DateTimeOffset? RevokedAt { get; set; }

    [Description("Địa chỉ IP lúc mở phiên")]
    public string? IpAddress { get; set; }
}

/// <summary>
/// Nhật ký truy cập dữ liệu người dùng (xem và ghi) — tách khỏi nhật ký API (không bị job dọn NhatKyApi xoá).
/// Không lưu payload thô: chỉ các trường nghiệp vụ giới hạn, ghi chú được che.
/// </summary>
[Description("Nhật ký truy cập dữ liệu người dùng")]
public class DataAccessAudit : BaseEntity
{
    [Description("Người thực hiện")]
    public Guid ActorUserId { get; set; }

    [Description("Chủ dữ liệu")]
    public Guid OwnerUserId { get; set; }

    [Description("Phiên truy cập (NULL = chủ dữ liệu tự thao tác hoặc mở phiên thất bại)")]
    public Guid? AccessId { get; set; }

    [Description("Hành động: open_access, close_access, view_summary, list_transactions, view_transaction, update_transaction, ...")]
    public string Action { get; set; } = "";

    [Description("Loại đối tượng: transaction, finance")]
    public string? TargetType { get; set; }

    [Description("Đối tượng")]
    public Guid? TargetId { get; set; }

    [Description("Mục đích / lý do")]
    public string? Reason { get; set; }

    [Description("Kết quả: ok, denied, conflict, invalid, not_found, disabled")]
    public string Result { get; set; } = "ok";

    [Description("Giá trị trước (JSON giới hạn trường)")]
    public string? BeforeJson { get; set; }

    [Description("Giá trị sau (JSON giới hạn trường)")]
    public string? AfterJson { get; set; }

    [Description("Mã yêu cầu (đối chiếu nhật ký máy chủ)")]
    public string? RequestId { get; set; }
}
