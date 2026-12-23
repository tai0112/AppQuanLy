using System.ComponentModel;
using LHT.Domain.Common;

namespace LHT.Domain.Entities;

/// <summary>
/// Ngưỡng vận hành do quản trị ghi đè lúc chạy (P1) — một dòng / khoá trong danh mục cho phép (LimitSettingCatalog). Không có dòng =
/// dùng giá trị cấu hình (appsettings). Mọi lần sửa ghi vào <see cref="LimitSettingAudit"/> (người sửa, trước / sau, lý do).
/// </summary>
[Description("Ngưỡng vận hành quản trị ghi đè lúc chạy")]
public class LimitSetting : BaseEntity
{
    [Description("Khoá ngưỡng (vd Uploads.MaxImageBytes)")]
    public string SettingKey { get; set; } = null!;

    [Description("Giá trị (chuỗi, đã kiểm tra biên)")]
    public string Value { get; set; } = null!;

    [Description("Quản trị viên sửa gần nhất")]
    public Guid? ActorUserId { get; set; }
}

/// <summary>Lịch sử sửa ngưỡng vận hành / tạm dừng upload / xoá thật tệp (chỉ thêm, không sửa).</summary>
[Description("Nhật ký sửa ngưỡng vận hành")]
public class LimitSettingAudit : BaseEntity
{
    [Description("Khoá ngưỡng / thao tác")]
    public string SettingKey { get; set; } = null!;

    [Description("Giá trị trước (NULL = theo cấu hình)")]
    public string? OldValue { get; set; }

    [Description("Giá trị sau (NULL = trả về cấu hình)")]
    public string? NewValue { get; set; }

    [Description("Quản trị viên thực hiện")]
    public Guid? ActorUserId { get; set; }

    [Description("Lý do")]
    public string? Reason { get; set; }
}

/// <summary>Số lần máy chủ từ chối yêu cầu theo ngày Việt Nam × mã HTTP × mã lỗi × nhóm chức năng (P1, cho Web Admin).</summary>
[Description("Thống kê yêu cầu bị từ chối")]
public class RejectionStat : BaseEntity
{
    [Description("Ngày Việt Nam (yyyyMMdd)")]
    public int DayKey { get; set; }

    [Description("Mã HTTP: 413, 415, 422, 429, 503")]
    public int StatusCode { get; set; }

    [Description("Mã lỗi ổn định (PAYLOAD_TOO_LARGE, RATE_LIMITED…)")]
    public string Code { get; set; } = null!;

    [Description("Nhóm chức năng (tên chính sách hoặc nhóm đường dẫn)")]
    public string Area { get; set; } = null!;

    [Description("Số lần")]
    public long Count { get; set; }
}
