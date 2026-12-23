using LHT.Api.Common;
using LHT.Api.Common.Limits;
using LHT.Application.Common;
using LHT.Application.Features.DataAccess;
using LHT.Application.Features.Finance;
using LHT.Application.Features.Permissions;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Options;

namespace LHT.Api.Controllers;

/// <summary>
/// Tài chính cá nhân cho web (chủ dữ liệu = người đăng nhập, lấy từ JWT; không nhận ownerId từ client).
/// Không thay đổi /sync hay API cũ của app.
/// </summary>
[Route("api/v1/me")]
public class MeFinanceController(FinanceQueryService finance, TransactionWriteService writer, TransactionImageService images, DataAccessService access,
    IPermissionService perms, IOptionsMonitor<WebDataOptions> options) : BaseApiController
{
    private WriteContext Ctx => new(CurrentUserId, null, null, HttpContext.TraceIdentifier);

    private void EnsurePersonalWrite()
    {
        if (!options.CurrentValue.PersonalWriteEnabled)
            throw new AppException("FEATURE_DISABLED", "Chức năng ghi trên web đang tắt — dùng ứng dụng để thêm / sửa", 403);
    }

    /// <summary>Tổng quan kỳ: thu, chi, top danh mục; kèm số dư tài khoản nếu có quyền Tài khoản.</summary>
    [HttpGet("finance/summary"), HasPermission(Perm.GiaoDich), RequestPolicy(RequestPolicies.ReportsRead)]
    public async Task<ActionResult<ApiResponse<FinanceSummaryDto>>> Summary([FromQuery] DateTimeOffset from, [FromQuery] DateTimeOffset toExclusive,
        [FromQuery] string? tz, CancellationToken ct)
    {
        var withBalances = await perms.HasAsync(CurrentUserId, Perm.TaiKhoan, ct);
        return OkResponse(await finance.SummaryAsync(CurrentUserId, from, toExclusive, tz, withBalances, ct));
    }

    /// <summary>Thu / chi nhiều kỳ liên tiếp (biểu đồ cột), kỳ cuối = end ("YYYY-MM"), count ≤ 24.</summary>
    [HttpGet("finance/trends"), HasPermission(Perm.GiaoDich), RequestPolicy(RequestPolicies.ReportsRead)]
    public async Task<ActionResult<ApiResponse<FinanceTrendsDto>>> Trends([FromQuery] string? end, [FromQuery] string? tz, CancellationToken ct, [FromQuery] int count = 6)
        => OkResponse(await finance.TrendsAsync(CurrentUserId, end, count, tz, ct));

    /// <summary>Phân tích một kỳ: thu / chi theo đoạn 7 ngày từ đầu kỳ và theo nguồn tiền (tối đa 93 ngày, [from, toExclusive)).</summary>
    [HttpGet("finance/breakdown"), HasPermission(Perm.GiaoDich), RequestPolicy(RequestPolicies.ReportsRead)]
    public async Task<ActionResult<ApiResponse<FinanceBreakdownDto>>> Breakdown([FromQuery] DateTimeOffset from, [FromQuery] DateTimeOffset toExclusive,
        [FromQuery] string? tz, CancellationToken ct)
        => OkResponse(await finance.BreakdownAsync(CurrentUserId, from, toExclusive, tz, ct));

    [HttpGet("finance/lookups"), HasPermission(Perm.GiaoDich)]
    public async Task<ActionResult<ApiResponse<FinanceLookupsDto>>> Lookups(CancellationToken ct) => OkResponse(await finance.LookupsAsync(CurrentUserId, ct));

    /// <summary>Nguồn tiền kèm số dư (quyền Tài khoản).</summary>
    [HttpGet("finance/accounts"), HasPermission(Perm.TaiKhoan)]
    public async Task<ActionResult<ApiResponse<FinanceSummaryDto>>> Accounts([FromQuery] string? tz, CancellationToken ct)
    {
        var now = DateTimeOffset.UtcNow;
        return OkResponse(await finance.SummaryAsync(CurrentUserId, now.AddDays(-1), now, tz, true, ct));
    }

    [HttpGet("transactions"), HasPermission(Perm.GiaoDich), RequestPolicy(RequestPolicies.ReportsRead)]
    public async Task<ActionResult<ApiResponse<TransactionPageDto>>> List([FromQuery] TransactionQuery q, CancellationToken ct)
        => OkResponse(await finance.ListAsync(CurrentUserId, q, options.CurrentValue.EffectiveMaxPageSize, ct));

    [HttpGet("transactions/{id:guid}"), HasPermission(Perm.GiaoDich)]
    public async Task<ActionResult<ApiResponse<TransactionDto>>> Get(Guid id, CancellationToken ct) => OkResponse(await finance.GetAsync(CurrentUserId, id, ct));

    /// <summary>Ảnh đính kèm của giao dịch (metadata).</summary>
    [HttpGet("transactions/{id:guid}/images"), HasPermission(Perm.GiaoDich)]
    public async Task<ActionResult<ApiResponse<List<TransactionImageDto>>>> Images(Guid id, CancellationToken ct) => OkResponse(await images.ListAsync(CurrentUserId, id, ct));

    /// <summary>Nội dung ảnh (nhị phân, không lưu đệm công khai).</summary>
    [HttpGet("transactions/{id:guid}/images/{attachmentId:guid}"), HasPermission(Perm.GiaoDich)]
    public async Task<IActionResult> Image(Guid id, Guid attachmentId, CancellationToken ct)
    {
        var (bytes, mime) = await images.OpenAsync(CurrentUserId, id, attachmentId, ct);
        return ImageResult.Create(Response, bytes, mime);
    }

    [HttpPost("transactions"), HasPermission(Perm.GiaoDich), RequestPolicy(RequestPolicies.FinanceWrite)]
    public async Task<ActionResult<ApiResponse<TransactionDto>>> Create(CreateTransactionRequest req, CancellationToken ct)
    {
        EnsurePersonalWrite();
        return OkResponse(await writer.CreateAsync(CurrentUserId, req with { Reason = null }, Ctx, ct));
    }

    [HttpPatch("transactions/{id:guid}"), HasPermission(Perm.GiaoDich), RequestPolicy(RequestPolicies.FinanceWrite)]
    public async Task<ActionResult<ApiResponse<TransactionDto>>> Update(Guid id, UpdateTransactionRequest req, CancellationToken ct)
    {
        EnsurePersonalWrite();
        return OkResponse(await writer.UpdateAsync(CurrentUserId, id, req with { Reason = null }, Ctx, ct));
    }

    [HttpDelete("transactions/{id:guid}"), HasPermission(Perm.GiaoDich), RequestPolicy(RequestPolicies.FinanceWrite)]
    public async Task<ActionResult<ApiResponse<bool>>> Delete(Guid id, [FromQuery] string version, CancellationToken ct)
    {
        EnsurePersonalWrite();
        await writer.DeleteAsync(CurrentUserId, id, new DeleteTransactionRequest(version, null), Ctx, ct);
        return OkResponse(true);
    }

    /// <summary>Cờ tính năng web của người đăng nhập.</summary>
    [HttpGet("web-features")]
    public ActionResult<ApiResponse<object>> Features()
        => OkResponse<object>(new { personalWriteEnabled = options.CurrentValue.PersonalWriteEnabled });

    /// <summary>Ai (quản trị viên) đã xem / sửa dữ liệu của tôi.</summary>
    [HttpGet("data-audits")]
    public async Task<ActionResult<ApiResponse<PagedResult<MyDataAuditDto>>>> MyAudits([FromQuery] int page = 1, [FromQuery] int pageSize = 30, CancellationToken ct = default)
        => OkResponse(await access.MineAsync(CurrentUserId, page, pageSize, ct));
}

/// <summary>Trả ảnh: không cho trình duyệt / proxy / CDN lưu đệm, không đoán kiểu, chỉ hiển thị inline.</summary>
internal static class ImageResult
{
    public static IActionResult Create(HttpResponse response, byte[] bytes, string mime)
    {
        response.Headers.CacheControl = "private, no-store";
        response.Headers["X-Content-Type-Options"] = "nosniff";
        response.Headers["Content-Security-Policy"] = "default-src 'none'; sandbox";
        return new FileContentResult(bytes, mime);
    }
}
