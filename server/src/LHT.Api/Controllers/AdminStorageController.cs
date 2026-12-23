using LHT.Api.Common;
using LHT.Application.Common;
using LHT.Application.Features.Files.Uploads;
using LHT.Application.Features.Permissions;
using Microsoft.AspNetCore.Mvc;

namespace LHT.Api.Controllers;

/// <summary>
/// Vận hành lưu trữ ảnh (quản trị, kiểm quyền tại server). Báo cáo chỉ đọc; backfill chạy lại an toàn (gán lại số dư từ bảng tệp).
/// Không có thao tác xoá tệp.
/// </summary>
[Route("api/v1/admin/storage")]
public class AdminStorageController(StorageMaintenanceService maintenance) : BaseApiController
{
    /// <summary>Tệp chưa được tham chiếu, cũ hơn 48 giờ (ứng viên dọn — chỉ báo cáo, dry-run).</summary>
    [HttpGet("unused-files"), HasPermission(Perm.QuanTriNhatKy)]
    public async Task<ActionResult<ApiResponse<StorageMaintenanceService.UnusedFilesReport>>> UnusedFiles([FromQuery] int limit = 200, CancellationToken ct = default)
        => OkResponse(await maintenance.UnusedFilesReportAsync(Math.Clamp(limit, 1, 1000), ct));

    /// <summary>Đối soát số dư hạn mức ↔ bảng tệp ↔ đĩa (chỉ đọc).</summary>
    [HttpGet("reconcile"), HasPermission(Perm.QuanTriNhatKy)]
    public async Task<ActionResult<ApiResponse<StorageMaintenanceService.ReconcileReport>>> Reconcile([FromQuery] int limit = 200, CancellationToken ct = default)
        => OkResponse(await maintenance.ReconcileAsync(Math.Clamp(limit, 1, 1000), ct));

    /// <summary>Tính lại số dư "đã lưu" của mọi tài khoản từ bảng tệp (idempotent).</summary>
    [HttpPost("quota/backfill"), HasPermission(Perm.QuanTriNhatKy)]
    public async Task<ActionResult<ApiResponse<StorageMaintenanceService.BackfillResult>>> Backfill(CancellationToken ct)
        => OkResponse(await maintenance.BackfillAsync(ct));
}
