using LHT.Api.Common;
using LHT.Application.Common;
using LHT.Application.Features.Grocery;
using LHT.Application.Features.Permissions;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;

namespace LHT.Api.Controllers;

/// <summary>
/// Đi chợ theo ngân sách — CHỈ đọc dữ liệu giá đã lưu trong SQL. Không bao giờ gọi website siêu thị trong request (worker riêng thu thập).
/// includeHidden (xem cả nguồn chưa bật hiển thị) chỉ dành cho quản trị Đi chợ.
/// </summary>
[Route("api/v1/grocery")]
[HasPermission(Perm.DiCho)]
public class GroceryController(GroceryQueryService query, ShoppingPlanService plans, IAuthorizationService authz) : BaseApiController
{
    private async Task<bool> HiddenAsync(bool requested) =>
        requested && (await authz.AuthorizeAsync(User, PermissionPolicyProvider.Prefix + Perm.QuanTriDiCho)).Succeeded;

    [HttpGet("config")]
    public async Task<ActionResult<ApiResponse<GroceryConfigDto>>> Config(CancellationToken ct) => OkResponse(await query.GetConfigAsync(ct));

    [HttpGet("stores")]
    public async Task<ActionResult<ApiResponse<List<GroceryStoreDto>>>> Stores([FromQuery] string? region, [FromQuery] bool includeHidden = false, CancellationToken ct = default)
        => OkResponse(await query.GetStoresAsync(region, await HiddenAsync(includeHidden), ct));

    [HttpGet("offers")]
    public async Task<ActionResult<ApiResponse<PagedResult<GroceryOfferDto>>>> Offers([FromQuery] Guid? storeId, [FromQuery] string? region, [FromQuery] string? channel,
        [FromQuery] string? product, [FromQuery] double? maxAgeHours, [FromQuery] bool includeHidden = false, [FromQuery] int page = 1, [FromQuery] int pageSize = 30,
        CancellationToken ct = default)
        => OkResponse(await query.GetOffersAsync(storeId, region, channel, product, maxAgeHours, await HiddenAsync(includeHidden), page, pageSize, ct));

    [HttpPost("suggestions")]
    public async Task<ActionResult<ApiResponse<SuggestResponse>>> Suggest([FromBody] SuggestRequest req, [FromQuery] bool includeHidden = false, CancellationToken ct = default)
        => OkResponse(await query.SuggestAsync(req, await HiddenAsync(includeHidden), ct));

    [HttpGet("plans")]
    public async Task<ActionResult<ApiResponse<List<PlanDto>>>> Plans(CancellationToken ct) => OkResponse(await plans.ListAsync(CurrentUserId, ct));

    [HttpGet("plans/{id:guid}")]
    public async Task<ActionResult<ApiResponse<PlanDto>>> Plan(Guid id, CancellationToken ct) => OkResponse(await plans.GetAsync(CurrentUserId, id, ct));

    [HttpPost("plans")]
    public async Task<ActionResult<ApiResponse<PlanDto>>> CreatePlan([FromBody] CreatePlanRequest req, CancellationToken ct) => OkResponse(await plans.CreateAsync(CurrentUserId, req, ct));

    [HttpPatch("plans/{id:guid}")]
    public async Task<ActionResult<ApiResponse<PlanDto>>> PatchPlan(Guid id, [FromBody] PatchPlanRequest req, CancellationToken ct) => OkResponse(await plans.PatchAsync(CurrentUserId, id, req, ct));

    [HttpDelete("plans/{id:guid}")]
    public async Task<ActionResult<ApiResponse<object>>> DeletePlan(Guid id, CancellationToken ct)
    {
        await plans.DeleteAsync(CurrentUserId, id, ct);
        return OkResponse<object>(new { id });
    }
}

/// <summary>
/// Quản trị Đi chợ (quyền QUAN_TRI.DI_CHO). Luồng nguồn: POST sources (nháp) → POST sources/{id}/versions/{v}/preview (job, 202) → GET jobs/{jobId}
/// (báo cáo tạm) → POST sources/{id}/versions/{v}/activate. "Chạy ngay" chỉ xếp job (202 + jobId), không tải trang trong request.
/// </summary>
[Route("api/v1/admin/grocery")]
[HasPermission(Perm.QuanTriDiCho)]
public class GroceryAdminController(GroceryAdminService admin, GroceryCsvImportService csv) : BaseApiController
{
    [HttpGet("sources")]
    public async Task<ActionResult<ApiResponse<AdminOverviewDto>>> Sources(CancellationToken ct) => OkResponse(await admin.OverviewAsync(ct));

    [HttpGet("sources/{id:guid}")]
    public async Task<ActionResult<ApiResponse<SourceAdminDto>>> Source(Guid id, CancellationToken ct) => OkResponse(await admin.GetAsync(id, ct));

    [HttpPost("sources")]
    public async Task<ActionResult<ApiResponse<SourceAdminDto>>> Create([FromBody] CreateSourceRequest req, CancellationToken ct) => OkResponse(await admin.CreateAsync(CurrentUserId, req, ct));

    [HttpPatch("sources/{id:guid}")]
    public async Task<ActionResult<ApiResponse<SourceAdminDto>>> Patch(Guid id, [FromBody] PatchSourceRequest req, CancellationToken ct) => OkResponse(await admin.PatchAsync(id, CurrentUserId, req, ct));

    [HttpPost("sources/{id:guid}/clone")]
    public async Task<ActionResult<ApiResponse<SourceAdminDto>>> Clone(Guid id, [FromBody] CloneSourceRequest req, CancellationToken ct) => OkResponse(await admin.CloneAsync(id, CurrentUserId, req, ct));

    [HttpPost("sources/{id:guid}/versions/{version:int}/preview")]
    public async Task<ActionResult<ApiResponse<RunAcceptedDto>>> Preview(Guid id, int version, CancellationToken ct)
        => Accepted(ApiResponse<RunAcceptedDto>.Ok(await admin.PreviewAsync(id, version, CurrentUserId, ct)));

    [HttpPost("sources/{id:guid}/versions/{version:int}/activate")]
    public async Task<ActionResult<ApiResponse<SourceAdminDto>>> Activate(Guid id, int version, CancellationToken ct) => OkResponse(await admin.ActivateAsync(id, version, CurrentUserId, ct));

    [HttpPost("sources/{id:guid}/rollback")]
    public async Task<ActionResult<ApiResponse<SourceAdminDto>>> Rollback(Guid id, CancellationToken ct) => OkResponse(await admin.RollbackAsync(id, CurrentUserId, ct));

    [HttpPost("sources/{id:guid}/runs")]
    public async Task<ActionResult<ApiResponse<RunAcceptedDto>>> Run(Guid id, CancellationToken ct)
        => Accepted(ApiResponse<RunAcceptedDto>.Ok(await admin.RunNowAsync(id, CurrentUserId, ct)));

    [HttpGet("jobs")]
    public async Task<ActionResult<ApiResponse<List<JobDto>>>> Jobs([FromQuery] Guid? sourceId, [FromQuery] int take = 50, CancellationToken ct = default)
        => OkResponse(await admin.JobsAsync(sourceId, take, ct));

    [HttpGet("jobs/{id:guid}")]
    public async Task<ActionResult<ApiResponse<JobDto>>> Job(Guid id, CancellationToken ct) => OkResponse(await admin.JobAsync(id, ct));

    [HttpGet("issues")]
    public async Task<ActionResult<ApiResponse<List<IssueDto>>>> Issues([FromQuery] Guid? sourceId, [FromQuery] Guid? jobId, [FromQuery] int take = 100, CancellationToken ct = default)
        => OkResponse(await admin.IssuesAsync(sourceId, jobId, take, ct));

    [HttpGet("listings")]
    public async Task<ActionResult<ApiResponse<List<ListingAdminDto>>>> Listings([FromQuery] string? match, [FromQuery] Guid? sourceId, [FromQuery] int take = 100, CancellationToken ct = default)
        => OkResponse(await admin.ListingsAsync(match, sourceId, take, ct));

    public sealed record MatchRequest(string? ProductKey, bool Reject, decimal? PackQuantity, string? PackUnit);

    [HttpPatch("listings/{id:guid}")]
    public async Task<ActionResult<ApiResponse<ListingAdminDto>>> Match(Guid id, [FromBody] MatchRequest req, CancellationToken ct)
        => OkResponse(await admin.MatchListingAsync(id, req.ProductKey, req.Reject, req.PackQuantity, req.PackUnit, ct));

    [HttpGet("pending")]
    public async Task<ActionResult<ApiResponse<List<PendingOfferDto>>>> Pending(CancellationToken ct) => OkResponse(await admin.PendingAsync(ct));

    public sealed record ReviewRequest(bool Approve);

    [HttpPost("offers/{id:guid}/review")]
    public async Task<ActionResult<ApiResponse<object>>> Review(Guid id, [FromBody] ReviewRequest req, CancellationToken ct)
    {
        await admin.ReviewOfferAsync(id, req.Approve, CurrentUserId, ct);
        return OkResponse<object>(new { id, req.Approve });
    }

    [HttpPost("import")]
    [RequestSizeLimit(1_200_000)]
    public async Task<ActionResult<ApiResponse<CsvImportResult>>> Import([FromBody] CsvImportRequest req, CancellationToken ct) => OkResponse(await csv.ImportAsync(req, ct));
}
