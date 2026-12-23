using LHT.Api.Common;
using LHT.Api.Common.Ops;
using LHT.Application.Common;
using LHT.Application.Features.Files.Uploads;
using LHT.Application.Features.Permissions;
using Microsoft.AspNetCore.Mvc;

namespace LHT.Api.Controllers;

/// <summary>
/// Vận hành giới hạn (P1, Web Admin). Xem: QUAN_TRI.NHAT_KY. Sửa ngưỡng / tạm dừng upload / xoá thật: QUAN_TRI.GIOI_HAN — quyền MỚI,
/// KHÔNG tự cấp cho ADMIN (người sở hữu hệ thống gán qua vai trò). Mọi thay đổi ghi nhật ký người sửa, trước / sau, lý do.
/// </summary>
[Route("api/v1/admin/ops")]
public class AdminOpsController(OpsAdminService ops, StorageMaintenanceService maintenance) : BaseApiController
{
    public sealed record SetLimitRequest(string? Key, long? Value, string? Reason);
    public sealed record ResetLimitRequest(string? Key, string? Reason);
    public sealed record PauseRequest(int? Minutes, string? Reason);
    public sealed record ReasonRequest(string? Reason);
    public sealed record PauseResult(DateTimeOffset? PausedUntil);

    [HttpGet("storage"), HasPermission(Perm.QuanTriNhatKy)]
    public async Task<ActionResult<ApiResponse<OpsAdminService.StorageStats>>> Storage([FromQuery] int top = 20, CancellationToken ct = default)
        => OkResponse(await ops.StatsAsync(top, ct));

    [HttpGet("rejections"), HasPermission(Perm.QuanTriNhatKy)]
    public async Task<ActionResult<ApiResponse<List<OpsAdminService.RejectionItem>>>> Rejections([FromQuery] int days = 7, CancellationToken ct = default)
        => OkResponse(await ops.RejectionsAsync(days, ct));

    [HttpGet("limits"), HasPermission(Perm.QuanTriNhatKy)]
    public async Task<ActionResult<ApiResponse<List<OpsAdminService.LimitItem>>>> Limits(CancellationToken ct)
        => OkResponse(await ops.ListAsync(ct));

    [HttpGet("audits"), HasPermission(Perm.QuanTriNhatKy)]
    public async Task<ActionResult<ApiResponse<List<OpsAdminService.AuditItem>>>> Audits([FromQuery] int limit = 100, CancellationToken ct = default)
        => OkResponse(await ops.AuditsAsync(limit, ct));

    /// <summary>Đặt ngưỡng (khoá trong body: khoá có dấu chấm, không đưa vào đường dẫn).</summary>
    [HttpPut("limits"), HasPermission(Perm.QuanTriGioiHan)]
    public async Task<ActionResult<ApiResponse<OpsAdminService.LimitItem>>> SetLimit([FromBody] SetLimitRequest req, CancellationToken ct)
    {
        if (req.Value is null) throw new LimitException(ErrorCodes.SettingInvalid, "Cần nhập giá trị", 422, "value");
        return OkResponse(await ops.SetAsync(req.Key ?? "", req.Value, req.Reason, CurrentUserId, ct));
    }

    /// <summary>Bỏ ghi đè → dùng lại giá trị cấu hình (appsettings).</summary>
    [HttpPost("limits/reset"), HasPermission(Perm.QuanTriGioiHan)]
    public async Task<ActionResult<ApiResponse<OpsAdminService.LimitItem>>> ResetLimit([FromBody] ResetLimitRequest req, CancellationToken ct)
        => OkResponse(await ops.SetAsync(req.Key ?? "", null, req.Reason, CurrentUserId, ct));

    [HttpPost("uploads/pause"), HasPermission(Perm.QuanTriGioiHan)]
    public async Task<ActionResult<ApiResponse<PauseResult>>> Pause([FromBody] PauseRequest req, CancellationToken ct)
    {
        if (req.Minutes is null) throw new LimitException(ErrorCodes.SettingInvalid, "Cần nhập số phút", 422, "minutes");
        return OkResponse(new PauseResult(await ops.PauseUploadsAsync(req.Minutes, req.Reason, CurrentUserId, ct)));
    }

    [HttpPost("uploads/resume"), HasPermission(Perm.QuanTriGioiHan)]
    public async Task<ActionResult<ApiResponse<PauseResult>>> Resume([FromBody] ReasonRequest req, CancellationToken ct)
        => OkResponse(new PauseResult(await ops.PauseUploadsAsync(null, req.Reason, CurrentUserId, ct)));

    /// <summary>Xoá thật tệp chưa dùng (hai bước). Uploads:RealDeleteEnabled=false (mặc định) → không xoá gì.</summary>
    [HttpPost("files/real-delete"), HasPermission(Perm.QuanTriGioiHan)]
    public async Task<ActionResult<ApiResponse<StorageMaintenanceService.RealDeleteResult>>> RealDelete(CancellationToken ct)
        => OkResponse(await maintenance.RealDeleteUnusedAsync(CurrentUserId, ct));
}
