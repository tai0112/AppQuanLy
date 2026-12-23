using LHT.Api.Common;
using LHT.Api.Common.Limits;
using LHT.Application.Common;
using LHT.Application.Features.Finance;
using LHT.Application.Features.Permissions;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Options;

namespace LHT.Api.Controllers;

/// <summary>
/// Kế hoạch cá nhân trên web (đợt C web V4): định mức chi tiêu (TAI_CHINH.DINH_MUC) và hũ tiết kiệm (TAI_CHINH.HU_TIET_KIEM).
/// Chủ dữ liệu = người đăng nhập (JWT). Ghi theo cờ WebData:PersonalWriteEnabled; không đổi /sync hay API cũ của app.
/// </summary>
[Route("api/v1/me")]
public class MePlanController(FinanceQueryService finance, PlanWriteService writer, IOptionsMonitor<WebDataOptions> options) : BaseApiController
{
    private void EnsurePersonalWrite()
    {
        if (!options.CurrentValue.PersonalWriteEnabled)
            throw new AppException("FEATURE_DISABLED", "Chức năng ghi trên web đang tắt — dùng ứng dụng để thêm / sửa", 403);
    }

    /// <summary>Mức sử dụng định mức tại mốc <c>at</c> (mặc định bây giờ) + nhóm chi chưa có hạn mức + 5 khoản chi lớn nhất của kỳ.</summary>
    [HttpGet("finance/budgets"), HasPermission(Perm.DinhMuc)]
    public async Task<ActionResult<ApiResponse<BudgetOverviewDto>>> Budgets([FromQuery] DateTimeOffset? at, [FromQuery] string? tz, CancellationToken ct)
        => OkResponse(await finance.BudgetsAsync(CurrentUserId, at, tz, ct));

    /// <summary>
    /// Ngày bắt đầu kỳ + tiền tệ cho màn Ngân sách — chỉ cần quyền Định mức (không suy ra / không yêu cầu quyền Giao dịch).
    /// Không gồm nguồn tiền / danh mục / giao dịch (định mức đã kèm danh mục + nguồn tiền tham chiếu).
    /// </summary>
    [HttpGet("finance/budgets/lookups"), HasPermission(Perm.DinhMuc)]
    public async Task<ActionResult<ApiResponse<PlanLookupsDto>>> BudgetLookups(CancellationToken ct) => OkResponse(await finance.PlanLookupsAsync(CurrentUserId, ct));

    /// <summary>Như <see cref="BudgetLookups"/> cho màn Hũ tiết kiệm (quyền Hũ).</summary>
    [HttpGet("jars/lookups"), HasPermission(Perm.HuTietKiem)]
    public async Task<ActionResult<ApiResponse<PlanLookupsDto>>> JarLookups(CancellationToken ct) => OkResponse(await finance.PlanLookupsAsync(CurrentUserId, ct));

    [HttpPost("budgets"), HasPermission(Perm.DinhMuc), RequestPolicy(RequestPolicies.FinanceWrite)]
    public async Task<ActionResult<ApiResponse<BudgetUsageDto>>> CreateBudget(CreateBudgetRequest req, CancellationToken ct)
    {
        EnsurePersonalWrite();
        return OkResponse(await writer.CreateBudgetAsync(CurrentUserId, req, HttpContext.TraceIdentifier, ct));
    }

    [HttpPatch("budgets/{id:guid}"), HasPermission(Perm.DinhMuc), RequestPolicy(RequestPolicies.FinanceWrite)]
    public async Task<ActionResult<ApiResponse<BudgetUsageDto>>> UpdateBudget(Guid id, UpdateBudgetRequest req, CancellationToken ct)
    {
        EnsurePersonalWrite();
        return OkResponse(await writer.UpdateBudgetAsync(CurrentUserId, id, req, HttpContext.TraceIdentifier, ct));
    }

    [HttpGet("jars"), HasPermission(Perm.HuTietKiem)]
    public async Task<ActionResult<ApiResponse<JarListDto>>> Jars(CancellationToken ct) => OkResponse(await finance.JarsAsync(CurrentUserId, ct));

    [HttpGet("jars/{id:guid}/ledger"), HasPermission(Perm.HuTietKiem)]
    public async Task<ActionResult<ApiResponse<JarLedgerDto>>> Ledger(Guid id, CancellationToken ct) => OkResponse(await finance.JarLedgerAsync(CurrentUserId, id, ct));

    [HttpPost("jars"), HasPermission(Perm.HuTietKiem), RequestPolicy(RequestPolicies.FinanceWrite)]
    public async Task<ActionResult<ApiResponse<JarDto>>> CreateJar(CreateJarRequest req, CancellationToken ct)
    {
        EnsurePersonalWrite();
        return OkResponse(await writer.CreateJarAsync(CurrentUserId, req, HttpContext.TraceIdentifier, ct));
    }

    [HttpPatch("jars/{id:guid}"), HasPermission(Perm.HuTietKiem), RequestPolicy(RequestPolicies.FinanceWrite)]
    public async Task<ActionResult<ApiResponse<JarDto>>> UpdateJar(Guid id, UpdateJarRequest req, CancellationToken ct)
    {
        EnsurePersonalWrite();
        return OkResponse(await writer.UpdateJarAsync(CurrentUserId, id, req, HttpContext.TraceIdentifier, ct));
    }

    /// <summary>Nạp / rút hũ (Id do web sinh — gửi lại không tạo trùng). Không có API nhập đè số dư hũ.</summary>
    [HttpPost("jars/{id:guid}/moves"), HasPermission(Perm.HuTietKiem), RequestPolicy(RequestPolicies.FinanceWrite)]
    public async Task<ActionResult<ApiResponse<JarMoveResultDto>>> Move(Guid id, JarMoveRequest req, CancellationToken ct)
    {
        EnsurePersonalWrite();
        return OkResponse(await writer.MoveAsync(CurrentUserId, id, req, HttpContext.TraceIdentifier, ct));
    }
}
