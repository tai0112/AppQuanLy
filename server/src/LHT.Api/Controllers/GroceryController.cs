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
/// Quản trị Đi chợ. Quyền tách (một quản trị cá nhân có thể giữ cả bốn):
///  • QUAN_TRI.DI_CHO — xem + cấu hình (nháp, khảo sát, chạy thử, nhân bản);
///  • QUAN_TRI.DI_CHO_DUYET_MIEN — duyệt / thu hồi miền website;
///  • QUAN_TRI.DI_CHO_VAN_HANH — chạy ngay, tạm dừng, huỷ lượt, bật / tắt thu thập;
///  • QUAN_TRI.DI_CHO_CONG_BO — kích hoạt / quay lại phiên bản, bật hiển thị, duyệt giá, nhập CSV.
/// Mọi thao tác mạng chỉ xếp job (202 + jobId); worker tải trang. Nhật ký quản trị ghi ai / lúc nào / phiên bản / lý do.
/// </summary>
[Route("api/v1/admin/grocery")]
[HasPermission(Perm.QuanTriDiCho)]
public class GroceryAdminController(GroceryAdminService admin, GroceryCsvImportService csv, GroceryHostPolicyService hosts, IPermissionService perms,
    GrocerySettingsService settings, GroceryImageService images) : BaseApiController
{
    // ───── Hình ảnh (V3.4): xem — QUAN_TRI.DI_CHO; xếp lượt tải — VAN_HANH; duyệt / ẩn / tải lên / thu hồi — CONG_BO ─────

    [HttpGet("sources/{id:guid}/images")]
    public async Task<ActionResult<ApiResponse<ImagesPageDto>>> Images(Guid id, [FromQuery] string? status, [FromQuery] int take = 100, CancellationToken ct = default)
        => OkResponse(await images.ListAsync(id, status, take, ct));

    [HttpPost("sources/{id:guid}/images/collect")]
    public async Task<ActionResult<ApiResponse<EnqueueResult>>> CollectImages(Guid id, CancellationToken ct)
    {
        await Require(Perm.QuanTriDiChoVanHanh, ct);
        return Accepted(ApiResponse<EnqueueResult>.Ok(await images.EnqueueAsync(id, "manual", CurrentUserId, ct)));
    }

    [HttpPost("sources/{id:guid}/images/approve-all")]
    public async Task<ActionResult<ApiResponse<object>>> ApproveAllImages(Guid id, CancellationToken ct)
    {
        await Require(Perm.QuanTriDiChoCongBo, ct);
        return OkResponse<object>(new { approved = await images.ApproveAllAsync(id, CurrentUserId, ct) });
    }

    public sealed record RevokeImagesRequest(string? Reason);

    [HttpPost("sources/{id:guid}/images/revoke")]
    public async Task<ActionResult<ApiResponse<object>>> RevokeImages(Guid id, [FromBody] RevokeImagesRequest? req, CancellationToken ct)
    {
        await Require(Perm.QuanTriDiChoCongBo, ct);
        return OkResponse<object>(new { revoked = await images.RevokeSourceAsync(id, CurrentUserId, req?.Reason, ct) });
    }

    [HttpGet("images/{id:guid}/preview")]
    public async Task<ActionResult<ApiResponse<ImagePreviewDto>>> PreviewImage(Guid id, CancellationToken ct) => OkResponse(await images.PreviewAsync(id, ct));

    public sealed record ImageActionRequest(string Action);

    [HttpPost("images/{id:guid}/review")]
    public async Task<ActionResult<ApiResponse<ImageItemDto>>> ReviewImage(Guid id, [FromBody] ImageActionRequest req, CancellationToken ct)
    {
        await Require(Perm.QuanTriDiChoCongBo, ct);
        return OkResponse(await images.ReviewAsync(id, req.Action, CurrentUserId, ct));
    }

    public sealed record UploadImageRequest(string DataBase64);

    /// <summary>Quản trị tải ảnh của mình lên cho đúng một mặt hàng nguồn (≤ 3 MB, base64) — qua cùng bộ xử lý, duyệt luôn.</summary>
    [HttpPost("listings/{id:guid}/image")]
    [RequestSizeLimit(4_500_000)]
    public async Task<ActionResult<ApiResponse<ImageItemDto>>> UploadImage(Guid id, [FromBody] UploadImageRequest req, CancellationToken ct)
    {
        await Require(Perm.QuanTriDiChoCongBo, ct);
        byte[] bytes;
        try { bytes = Convert.FromBase64String(req.DataBase64 ?? ""); }
        catch (FormatException) { throw new AppException(ErrorCodes.Validation, "Dữ liệu ảnh không phải base64"); }
        return OkResponse(await images.UploadAsync(id, bytes, CurrentUserId, ct));
    }

    /// <summary>Cài đặt chung (giờ coi giá là cũ, ngưỡng lệch giá chờ duyệt). Xem: QUAN_TRI.DI_CHO; sửa: QUAN_TRI.DI_CHO_VAN_HANH.</summary>
    [HttpGet("settings")]
    public async Task<ActionResult<ApiResponse<GrocerySettingsDto>>> Settings(CancellationToken ct) => OkResponse(await settings.GetAsync(ct));

    [HttpPut("settings")]
    public async Task<ActionResult<ApiResponse<GrocerySettingsDto>>> SaveSettings([FromBody] GrocerySettingsRequest req, CancellationToken ct)
    {
        await Require(Perm.QuanTriDiChoVanHanh, ct);
        return OkResponse(await settings.UpdateAsync(CurrentUserId, req, ct));
    }

    [HttpGet("sources")]
    public async Task<ActionResult<ApiResponse<AdminOverviewDto>>> Sources(CancellationToken ct) => OkResponse(await admin.OverviewAsync(ct));

    [HttpGet("sources/{id:guid}")]
    public async Task<ActionResult<ApiResponse<SourceAdminDto>>> Source(Guid id, CancellationToken ct) => OkResponse(await admin.GetAsync(id, ct));

    /// <summary>Tạo nguồn: luôn là nháp, tắt thu thập + hiển thị (không cần quyền công bố).</summary>
    [HttpPost("sources")]
    public async Task<ActionResult<ApiResponse<SourceAdminDto>>> Create([FromBody] CreateSourceRequest req, CancellationToken ct) => OkResponse(await admin.CreateAsync(CurrentUserId, req, ct));

    /// <summary>Sửa nguồn: quyền kiểm theo từng trường — cấu hình (QUAN_TRI.DI_CHO), vận hành (thu thập / lịch / tạm dừng), công bố (hiển thị / trạng thái pháp lý).</summary>
    [HttpPatch("sources/{id:guid}")]
    public async Task<ActionResult<ApiResponse<SourceAdminDto>>> Patch(Guid id, [FromBody] PatchSourceRequest req, CancellationToken ct)
    {
        if (req.CollectEnabled is not null || req.ScheduleEnabled is not null || req.ScheduleTime is not null || req.Pause || req.Resume || req.ImagesCollect is not null)
            await Require(Perm.QuanTriDiChoVanHanh, ct);
        if (req.DisplayEnabled is not null || req.DisplayStatus is not null || req.CollectStatus is not null || req.ImagesDisplay is not null)
            await Require(Perm.QuanTriDiChoCongBo, ct);
        return OkResponse(await admin.PatchAsync(id, CurrentUserId, req, ct));
    }

    /// <summary>Nhân bản: chỉ chép cấu hình thành nháp mới; không chép lịch sử giá, không chép quyền công bố, thu thập / hiển thị tắt.</summary>
    [HttpPost("sources/{id:guid}/clone")]
    public async Task<ActionResult<ApiResponse<SourceAdminDto>>> Clone(Guid id, [FromBody] CloneSourceRequest req, CancellationToken ct) => OkResponse(await admin.CloneAsync(id, CurrentUserId, req, ct));

    [HttpPost("sources/{id:guid}/versions/{version:int}/preview")]
    public async Task<ActionResult<ApiResponse<RunAcceptedDto>>> Preview(Guid id, int version, [FromBody] PreviewRequest? req, CancellationToken ct)
        => Accepted(ApiResponse<RunAcceptedDto>.Ok(await admin.PreviewAsync(id, version, CurrentUserId, ct, req)));

    [HttpPost("sources/{id:guid}/versions/{version:int}/discover-preview")]
    public async Task<ActionResult<ApiResponse<RunAcceptedDto>>> DiscoverPreview(Guid id, int version, [FromBody] PreviewRequest? req, CancellationToken ct)
        => Accepted(ApiResponse<RunAcceptedDto>.Ok(await admin.DiscoverPreviewAsync(id, version, CurrentUserId, req, ct)));

    [HttpPost("sources/{id:guid}/versions/{version:int}/activate")]
    public async Task<ActionResult<ApiResponse<SourceAdminDto>>> Activate(Guid id, int version, [FromBody] ActivateRequest? req, CancellationToken ct)
    {
        await Require(Perm.QuanTriDiChoCongBo, ct);
        return OkResponse(await admin.ActivateAsync(id, version, CurrentUserId, ct, req));
    }

    public sealed record RollbackRequest(int? ToVersion, string? Reason);

    [HttpPost("sources/{id:guid}/rollback")]
    public async Task<ActionResult<ApiResponse<SourceAdminDto>>> Rollback(Guid id, [FromBody] RollbackRequest? req, CancellationToken ct)
    {
        await Require(Perm.QuanTriDiChoCongBo, ct);
        return OkResponse(await admin.RollbackAsync(id, CurrentUserId, ct, req?.ToVersion));
    }

    [HttpPost("sources/{id:guid}/runs")]
    public async Task<ActionResult<ApiResponse<RunAcceptedDto>>> Run(Guid id, [FromBody] RunRequestDto? req, CancellationToken ct)
    {
        await Require(Perm.QuanTriDiChoVanHanh, ct);
        return Accepted(ApiResponse<RunAcceptedDto>.Ok(await admin.RunNowAsync(id, CurrentUserId, ct, req)));
    }

    /// <summary>Khảo sát 1–3 URL mẫu trên miền đã duyệt của nguồn: xếp job inspect, worker tải + phân tích (HTML đã làm sạch, không hiển thị HTML gốc).</summary>
    [HttpPost("sources/{id:guid}/inspect")]
    public async Task<ActionResult<ApiResponse<RunAcceptedDto>>> Inspect(Guid id, [FromBody] GroceryAdminService.InspectRequest req, CancellationToken ct)
        => Accepted(ApiResponse<RunAcceptedDto>.Ok(await admin.InspectAsync(id, CurrentUserId, req, ct)));

    [HttpGet("sources/{id:guid}/targets")]
    public async Task<ActionResult<ApiResponse<PagedResult<GroceryAdminService.TargetDto>>>> Targets(Guid id, [FromQuery] string? scope, [FromQuery] string? status,
        [FromQuery] int? version, [FromQuery] int page = 1, [FromQuery] int pageSize = 50, CancellationToken ct = default)
        => OkResponse(await admin.TargetsAsync(id, scope, status, version, page, pageSize, ct));

    [HttpGet("capabilities")]
    public async Task<ActionResult<ApiResponse<AdminOverviewDto>>> Capabilities(CancellationToken ct) => OkResponse(await admin.OverviewAsync(ct));

    [HttpGet("templates")]
    public ActionResult<ApiResponse<IReadOnlyList<SourceTemplateDto>>> Templates() => OkResponse(GroceryTemplates.All());

    [HttpGet("audit")]
    public async Task<ActionResult<ApiResponse<List<AuditDto>>>> Audit([FromQuery] Guid? sourceId, [FromQuery] int take = 100, CancellationToken ct = default)
        => OkResponse(await hosts.AuditAsync(sourceId, take, ct));

    // ── Chính sách miền ──
    [HttpGet("host-policies")]
    public async Task<ActionResult<ApiResponse<List<HostPolicyDto>>>> HostPolicies(CancellationToken ct) => OkResponse(await hosts.ListAsync(ct));

    /// <summary>Gửi yêu cầu duyệt miền (trạng thái chờ duyệt) — người cấu hình được gửi; duyệt cần quyền riêng.</summary>
    [HttpPost("host-policies")]
    public async Task<ActionResult<ApiResponse<HostPolicyDto>>> RequestHost([FromBody] HostPolicyRequest req, CancellationToken ct)
        => OkResponse(await hosts.RequestAsync(CurrentUserId, req, ct));

    [HttpPost("host-policies/{id:guid}/approve")]
    public async Task<ActionResult<ApiResponse<HostPolicyDto>>> ApproveHost(Guid id, [FromBody] HostPolicyRequest req, CancellationToken ct)
    {
        await Require(Perm.QuanTriDiChoDuyetMien, ct);
        return OkResponse(await hosts.ApproveAsync(id, CurrentUserId, req, ct));
    }

    public sealed record ReasonRequest(string? Reason);

    [HttpPost("host-policies/{id:guid}/revoke")]
    public async Task<ActionResult<ApiResponse<HostPolicyDto>>> RevokeHost(Guid id, [FromBody] ReasonRequest req, CancellationToken ct)
    {
        await Require(Perm.QuanTriDiChoDuyetMien, ct);
        return OkResponse(await hosts.RevokeAsync(id, CurrentUserId, req.Reason, ct));
    }

    [HttpGet("jobs")]
    public async Task<ActionResult<ApiResponse<List<JobDto>>>> Jobs([FromQuery] Guid? sourceId, [FromQuery] int take = 50, CancellationToken ct = default)
        => OkResponse(await admin.JobsAsync(sourceId, take, ct));

    [HttpGet("jobs/{id:guid}")]
    public async Task<ActionResult<ApiResponse<JobDto>>> Job(Guid id, CancellationToken ct) => OkResponse(await admin.JobAsync(id, ct));

    /// <summary>Huỷ lượt: đang chờ → huỷ ngay; đang chạy → yêu cầu dừng, worker dừng trước yêu cầu mạng kế tiếp.</summary>
    [HttpPost("jobs/{id:guid}/cancel")]
    public async Task<ActionResult<ApiResponse<JobDto>>> CancelJob(Guid id, [FromBody] ReasonRequest? req, CancellationToken ct)
    {
        await Require(Perm.QuanTriDiChoVanHanh, ct);
        return OkResponse(await admin.CancelJobAsync(id, CurrentUserId, req?.Reason, ct));
    }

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
        await Require(Perm.QuanTriDiChoCongBo, ct);
        await admin.ReviewOfferAsync(id, req.Approve, CurrentUserId, ct);
        return OkResponse<object>(new { id, req.Approve });
    }

    [HttpPost("import")]
    [RequestSizeLimit(1_200_000)]
    public async Task<ActionResult<ApiResponse<CsvImportResult>>> Import([FromBody] CsvImportRequest req, CancellationToken ct)
    {
        await Require(Perm.QuanTriDiChoCongBo, ct);
        return OkResponse(await csv.ImportAsync(req, ct));
    }

    private async Task Require(string code, CancellationToken ct)
    {
        if (!await perms.HasAsync(CurrentUserId, code, ct)) throw AppException.Forbidden($"Cần quyền {code}");
    }
}

/// <summary>
/// Ảnh sản phẩm đã duyệt (WebP ~192 px). Ẩn danh để thẻ ảnh / Image.network tải được, nhưng chỉ phục vụ ảnh ĐÃ DUYỆT của nguồn đang bật
/// hiện ảnh + hiện giá, đúng phiên bản trong URL (thu hồi / ẩn / thay ảnh → 404 ngay). URL có phiên bản → cho phép lưu đệm lâu.
/// </summary>
[Route("api/v1/grocery/images")]
[AllowAnonymous]
public class GroceryImagesController(GroceryImageService images) : ControllerBase
{
    [HttpGet("{id:guid}/{version:int}.webp")]
    public async Task<IActionResult> Get(Guid id, int version, CancellationToken ct)
    {
        var img = await images.GetPublicAsync(id, version, ct);
        if (img is null) return NotFound();
        var etag = $"\"{img.Value.Hash[..32]}\"";
        Response.Headers.CacheControl = "public, max-age=604800, immutable";
        Response.Headers.ETag = etag;
        Response.Headers["X-Content-Type-Options"] = "nosniff";
        Response.Headers["Content-Security-Policy"] = "default-src 'none'";
        if (Request.Headers.IfNoneMatch == etag) return StatusCode(304);
        return File(img.Value.Bytes, img.Value.ContentType);
    }
}
