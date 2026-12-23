using LHT.Api.Common;
using LHT.Application.Common;
using LHT.Application.Features.Permissions;
using LHT.Application.Features.Social;
using Microsoft.AspNetCore.Mvc;

namespace LHT.Api.Controllers;

[Route("api/v1/admin")]
public class AdminController(AdminService admin, PostStreakService streaks) : BaseApiController
{
    [HttpGet("roles"), HasPermission(Perm.QuanTriVaiTro)]
    public async Task<ActionResult<ApiResponse<List<RoleDto>>>> Roles(CancellationToken ct) => OkResponse(await admin.GetRolesAsync(ct));

    [HttpPost("roles"), HasPermission(Perm.QuanTriVaiTro)]
    public async Task<ActionResult<ApiResponse<Guid>>> CreateRole(SaveRoleRequest req, CancellationToken ct) => OkResponse(await admin.SaveRoleAsync(null, req, ct));

    [HttpPut("roles/{id:guid}"), HasPermission(Perm.QuanTriVaiTro)]
    public async Task<ActionResult<ApiResponse<Guid>>> UpdateRole(Guid id, SaveRoleRequest req, CancellationToken ct) => OkResponse(await admin.SaveRoleAsync(id, req, ct));

    [HttpDelete("roles/{id:guid}"), HasPermission(Perm.QuanTriVaiTro)]
    public async Task<ActionResult<ApiResponse<bool>>> DeleteRole(Guid id, CancellationToken ct)
    {
        await admin.DeleteRoleAsync(id, ct);
        return OkResponse(true);
    }

    [HttpPut("roles/{id:guid}/operations"), HasPermission(Perm.QuanTriVaiTro)]
    public async Task<ActionResult<ApiResponse<bool>>> SetRoleOperations(Guid id, SetIdsRequest req, CancellationToken ct)
    {
        await admin.SetRoleOperationsAsync(id, req.Ids, ct);
        return OkResponse(true);
    }

    [HttpGet("modules"), HasPermission(Perm.QuanTriVaiTro)]
    public async Task<ActionResult<ApiResponse<List<ModuleDto>>>> Modules(CancellationToken ct) => OkResponse(await admin.GetModulesAsync(ct));

    [HttpGet("operations"), HasPermission(Perm.QuanTriVaiTro)]
    public async Task<ActionResult<ApiResponse<List<OperationDto>>>> Operations(CancellationToken ct) => OkResponse(await admin.GetOperationsAsync(ct));

    [HttpPost("operations"), HasPermission(Perm.QuanTriChucNang)]
    public async Task<ActionResult<ApiResponse<Guid>>> CreateOperation(SaveOperationRequest req, CancellationToken ct) => OkResponse(await admin.SaveOperationAsync(null, req, ct));

    [HttpPut("operations/{id:guid}"), HasPermission(Perm.QuanTriChucNang)]
    public async Task<ActionResult<ApiResponse<Guid>>> UpdateOperation(Guid id, SaveOperationRequest req, CancellationToken ct) => OkResponse(await admin.SaveOperationAsync(id, req, ct));

    [HttpGet("users"), HasPermission(Perm.QuanTriNguoiDung)]
    public async Task<ActionResult<ApiResponse<List<AdminUserDto>>>> Users([FromQuery] string? q, CancellationToken ct) => OkResponse(await admin.GetUsersAsync(q, ct));

    /// <summary>Phân trang thật cho web quản trị (giữ nguyên GET /admin/users cho app).</summary>
    [HttpGet("users/paged"), HasPermission(Perm.QuanTriNguoiDung)]
    public async Task<ActionResult<ApiResponse<PagedResult<AdminUserDto>>>> UsersPaged([FromQuery] string? q, [FromQuery] int page = 1, [FromQuery] int pageSize = 30, CancellationToken ct = default)
        => OkResponse(await admin.GetUsersPagedAsync(q, page, pageSize, ct));

    [HttpPost("users"), HasPermission(Perm.QuanTriNguoiDung)]
    public async Task<ActionResult<ApiResponse<Guid>>> CreateUser(CreateUserRequest req, CancellationToken ct) => OkResponse(await admin.CreateUserAsync(req, ct, CurrentUserId));

    [HttpPost("users/{id:guid}/password"), HasPermission(Perm.QuanTriNguoiDung)]
    public async Task<ActionResult<ApiResponse<bool>>> ResetPassword(Guid id, ResetPasswordRequest req, CancellationToken ct)
    {
        await admin.ResetPasswordAsync(id, req.NewPassword, ct, CurrentUserId);
        return OkResponse(true);
    }

    [HttpPost("users/{id:guid}/lock"), HasPermission(Perm.QuanTriNguoiDung)]
    public async Task<ActionResult<ApiResponse<bool>>> SetLocked(Guid id, SetLockedRequest req, CancellationToken ct)
    {
        await admin.SetLockedAsync(CurrentUserId, id, req.Locked, ct);
        return OkResponse(true);
    }

    [HttpDelete("users/{id:guid}"), HasPermission(Perm.QuanTriNguoiDung)]
    public async Task<ActionResult<ApiResponse<bool>>> DeleteUser(Guid id, CancellationToken ct)
    {
        await admin.DeleteUserAsync(CurrentUserId, id, ct);
        return OkResponse(true);
    }

    [HttpPut("users/{id:guid}/roles"), HasPermission(Perm.QuanTriNguoiDung)]
    public async Task<ActionResult<ApiResponse<bool>>> SetUserRoles(Guid id, SetIdsRequest req, CancellationToken ct)
    {
        await admin.SetUserRolesAsync(id, req.Ids, ct, CurrentUserId);
        return OkResponse(true);
    }

    // ----- Nhật ký hệ thống & API -----
    [HttpGet("logs"), HasPermission(Perm.QuanTriNhatKy)]
    public async Task<ActionResult<ApiResponse<LHT.Application.Features.Dtos.Admin.PagedResult<LHT.Application.Features.Dtos.Admin.ApiLogDto>>>> Logs(
        [FromQuery] LHT.Application.Features.Dtos.Admin.ApiLogFilterQuery query, CancellationToken ct)
        => OkResponse(await admin.GetApiLogsAsync(query, ct));

    [HttpGet("logs/stats"), HasPermission(Perm.QuanTriNhatKy)]
    public async Task<ActionResult<ApiResponse<LHT.Application.Features.Dtos.Admin.ApiLogStatsDto>>> LogStats(CancellationToken ct)
        => OkResponse(await admin.GetApiLogStatsAsync(ct));

    [HttpGet("logs/{id:guid}"), HasPermission(Perm.QuanTriNhatKy)]
    public async Task<ActionResult<ApiResponse<LHT.Application.Features.Dtos.Admin.ApiLogDto>>> LogDetail(Guid id, CancellationToken ct)
        => OkResponse(await admin.GetApiLogDetailAsync(id, ct));

    [HttpDelete("logs"), HasPermission(Perm.QuanTriNhatKy)]
    public async Task<ActionResult<ApiResponse<int>>> ClearLogs([FromQuery] int keepDays = 30, CancellationToken ct = default)
        => OkResponse(await admin.ClearApiLogsAsync(keepDays, ct));

    // ----- Chuỗi đăng bài (chỉ số liệu, không trả nội dung bài) -----
    [HttpGet("streaks"), HasPermission(Perm.QuanTriChuoiDangBai)]
    public async Task<ActionResult<ApiResponse<PagedResult<AdminStreakRow>>>> Streaks([FromQuery] string? q, [FromQuery] int page = 1, [FromQuery] int pageSize = 30, CancellationToken ct = default)
        => OkResponse(await streaks.AdminListAsync(q, page, pageSize, ct));

    [HttpGet("streaks/{userId:guid}"), HasPermission(Perm.QuanTriChuoiDangBai)]
    public async Task<ActionResult<ApiResponse<AdminStreakDetail>>> StreakDetail(Guid userId, CancellationToken ct)
        => OkResponse(await streaks.AdminDetailAsync(userId, ct));

    [HttpPost("streaks/{userId:guid}/recompute"), HasPermission(Perm.QuanTriChuoiDangBai)]
    public async Task<ActionResult<ApiResponse<AdminStreakDetail>>> RecomputeStreak(Guid userId, AdminRecomputeRequest req, CancellationToken ct)
        => OkResponse(await streaks.AdminRecomputeAsync(CurrentUserId, userId, req.Reason, ct));

    [HttpPost("streaks/backfill"), HasPermission(Perm.QuanTriChuoiDangBai)]
    public async Task<ActionResult<ApiResponse<BackfillResult>>> BackfillStreaks(BackfillRequest req, CancellationToken ct)
        => OkResponse(await streaks.BackfillAsync(CurrentUserId, req, ct));

    [HttpGet("streaks/audits"), HasPermission(Perm.QuanTriChuoiDangBai)]
    public async Task<ActionResult<ApiResponse<List<AdminStreakAuditDto>>>> StreakAudits(CancellationToken ct)
        => OkResponse(await streaks.SystemAuditsAsync(ct));
}
