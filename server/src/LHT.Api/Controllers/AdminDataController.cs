using LHT.Api.Common;
using LHT.Application.Common;
using LHT.Application.Features.DataAccess;
using LHT.Application.Features.Finance;
using LHT.Application.Features.Permissions;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Options;

namespace LHT.Api.Controllers;

/// <summary>
/// Quản trị dữ liệu từng người dùng: /api/v1/admin/data/... (tiền tố riêng để NhatKyApi không lưu nội dung — xem ApiLogOptions).
/// Actor = người đăng nhập (JWT), owner = {userId} trên route. Mọi API dữ liệu cần header X-Data-Access-Id (phiên truy cập
/// mở bằng POST .../access với lý do). Không giả danh, không đổi /sync.
/// </summary>
[Route("api/v1/admin/data")]
public class AdminDataController(DataAccessService access, FinanceQueryService finance, TransactionWriteService writer, TransactionImageService images,
    IPermissionService perms, IOptionsMonitor<WebDataOptions> options)
    : BaseApiController
{
    public const string AccessHeader = "X-Data-Access-Id";

    private Guid? AccessId => Guid.TryParse(Request.Headers[AccessHeader].ToString(), out var id) ? id : null;
    private string RequestId => HttpContext.TraceIdentifier;

    [HttpGet("capabilities")]
    public async Task<ActionResult<ApiResponse<DataCapabilitiesDto>>> Capabilities(CancellationToken ct) => OkResponse(await access.CapabilitiesAsync(CurrentUserId, ct));

    /// <summary>Tìm chủ dữ liệu (tối đa 50, trường tối thiểu; email che một phần).</summary>
    [HttpGet("owners"), HasPermission(Perm.QuanTriDuLieuGiaoDichXem)]
    public async Task<ActionResult<ApiResponse<List<DataOwnerDto>>>> Owners([FromQuery] string? q, CancellationToken ct) => OkResponse(await access.SearchOwnersAsync(q, ct));

    [HttpGet("users/{userId:guid}"), HasPermission(Perm.QuanTriDuLieuGiaoDichXem)]
    public async Task<ActionResult<ApiResponse<DataOwnerDto>>> Owner(Guid userId, CancellationToken ct) => OkResponse(await access.GetOwnerAsync(userId, ct));

    [HttpPost("users/{userId:guid}/access"), HasPermission(Perm.QuanTriDuLieuGiaoDichXem)]
    public async Task<ActionResult<ApiResponse<DataAccessDto>>> Open(Guid userId, OpenDataAccessRequest req, CancellationToken ct)
        => OkResponse(await access.OpenAsync(CurrentUserId, userId, req, HttpContext.Connection.RemoteIpAddress?.ToString(), RequestId, ct));

    [HttpDelete("users/{userId:guid}/access/{accessId:guid}")]
    public async Task<ActionResult<ApiResponse<bool>>> Close(Guid userId, Guid accessId, CancellationToken ct)
    {
        await access.CloseAsync(CurrentUserId, userId, accessId, RequestId, ct);
        return OkResponse(true);
    }

    [HttpGet("users/{userId:guid}/finance/summary"), HasPermission(Perm.QuanTriDuLieuGiaoDichXem)]
    public async Task<ActionResult<ApiResponse<FinanceSummaryDto>>> Summary(Guid userId, [FromQuery] DateTimeOffset from, [FromQuery] DateTimeOffset toExclusive,
        [FromQuery] string? tz, CancellationToken ct)
    {
        await access.RequireAsync(CurrentUserId, userId, AccessId, false, "view_summary", null, RequestId, ct);
        return OkResponse(await finance.SummaryAsync(userId, from, toExclusive, tz, true, ct));
    }

    [HttpGet("users/{userId:guid}/finance/trends"), HasPermission(Perm.QuanTriDuLieuGiaoDichXem)]
    public async Task<ActionResult<ApiResponse<FinanceTrendsDto>>> Trends(Guid userId, [FromQuery] string? end, [FromQuery] string? tz, CancellationToken ct, [FromQuery] int count = 6)
    {
        await access.RequireAsync(CurrentUserId, userId, AccessId, false, "view_summary", null, RequestId, ct);
        return OkResponse(await finance.TrendsAsync(userId, end, count, tz, ct));
    }

    /// <summary>Phân tích kỳ của người dùng (theo tuần, theo nguồn tiền): cần phiên truy cập hợp lệ, ghi nhật ký "view_breakdown".</summary>
    [HttpGet("users/{userId:guid}/finance/breakdown"), HasPermission(Perm.QuanTriDuLieuGiaoDichXem)]
    public async Task<ActionResult<ApiResponse<FinanceBreakdownDto>>> Breakdown(Guid userId, [FromQuery] DateTimeOffset from, [FromQuery] DateTimeOffset toExclusive,
        [FromQuery] string? tz, CancellationToken ct)
    {
        await access.RequireAsync(CurrentUserId, userId, AccessId, false, "view_breakdown", null, RequestId, ct);
        return OkResponse(await finance.BreakdownAsync(userId, from, toExclusive, tz, ct));
    }

    /// <summary>Định mức của người dùng (chỉ đọc): quyền xem + quyền RIÊNG xem ngân sách, phiên hợp lệ, ghi nhật ký "view_budgets".</summary>
    [HttpGet("users/{userId:guid}/finance/budgets"), HasPermission(Perm.QuanTriDuLieuGiaoDichXem), HasPermission(Perm.QuanTriDuLieuNganSachXem)]
    public async Task<ActionResult<ApiResponse<BudgetOverviewDto>>> Budgets(Guid userId, [FromQuery] DateTimeOffset? at, [FromQuery] string? tz, CancellationToken ct)
    {
        await access.RequireAsync(CurrentUserId, userId, AccessId, Perm.QuanTriDuLieuNganSachXem, "view_budgets", null, RequestId, ct);
        return OkResponse(await finance.BudgetsAsync(userId, at, tz, ct));
    }

    /// <summary>Hũ tiết kiệm của người dùng (chỉ đọc): quyền xem + quyền RIÊNG xem hũ, phiên hợp lệ, ghi nhật ký "view_jars".</summary>
    [HttpGet("users/{userId:guid}/jars"), HasPermission(Perm.QuanTriDuLieuGiaoDichXem), HasPermission(Perm.QuanTriDuLieuHuXem)]
    public async Task<ActionResult<ApiResponse<JarListDto>>> Jars(Guid userId, CancellationToken ct)
    {
        await access.RequireAsync(CurrentUserId, userId, AccessId, Perm.QuanTriDuLieuHuXem, "view_jars", null, RequestId, ct);
        return OkResponse(await finance.JarsAsync(userId, ct));
    }

    /// <summary>Lịch sử nạp / rút một hũ của người dùng (chỉ đọc), ghi nhật ký "view_jar_ledger" kèm mã hũ.</summary>
    [HttpGet("users/{userId:guid}/jars/{jarId:guid}/ledger"), HasPermission(Perm.QuanTriDuLieuGiaoDichXem), HasPermission(Perm.QuanTriDuLieuHuXem)]
    public async Task<ActionResult<ApiResponse<JarLedgerDto>>> JarLedger(Guid userId, Guid jarId, CancellationToken ct)
    {
        var s = await access.RequireAsync(CurrentUserId, userId, AccessId, Perm.QuanTriDuLieuHuXem, "view_jar_ledger", jarId, RequestId, ct);
        try { return OkResponse(await finance.JarLedgerAsync(userId, jarId, ct)); }
        catch (AppException ex) when (ex.StatusCode == 404)
        {
            await access.RecordAsync(CurrentUserId, userId, s.Id, "view_jar_ledger", "not_found", null, jarId, RequestId, ct);
            throw;
        }
    }

    /// <summary>
    /// Tab nào có dữ liệu (số giao dịch; số định mức / hũ CHỈ khi người xem có quyền riêng, không thì null): cần phiên hợp lệ, ghi nhật ký
    /// "view_availability". Web ẩn tab Phân tích / Ngân sách / Hũ khi không có quyền hoặc không có dữ liệu.
    /// </summary>
    [HttpGet("users/{userId:guid}/finance/availability"), HasPermission(Perm.QuanTriDuLieuGiaoDichXem)]
    public async Task<ActionResult<ApiResponse<DataAvailabilityDto>>> Availability(Guid userId, CancellationToken ct)
    {
        await access.RequireAsync(CurrentUserId, userId, AccessId, false, "view_availability", null, RequestId, ct);
        var codes = await perms.GetCodesAsync(CurrentUserId, ct);
        return OkResponse(await finance.AvailabilityAsync(userId, codes.Contains(Perm.QuanTriDuLieuNganSachXem), codes.Contains(Perm.QuanTriDuLieuHuXem), ct));
    }

    [HttpGet("users/{userId:guid}/finance/lookups"), HasPermission(Perm.QuanTriDuLieuGiaoDichXem)]
    public async Task<ActionResult<ApiResponse<FinanceLookupsDto>>> Lookups(Guid userId, CancellationToken ct)
    {
        await access.RequireAsync(CurrentUserId, userId, AccessId, false, "view_lookups", null, RequestId, ct);
        return OkResponse(await finance.LookupsAsync(userId, ct));
    }

    [HttpGet("users/{userId:guid}/transactions"), HasPermission(Perm.QuanTriDuLieuGiaoDichXem)]
    public async Task<ActionResult<ApiResponse<TransactionPageDto>>> List(Guid userId, [FromQuery] TransactionQuery q, CancellationToken ct)
    {
        await access.RequireAsync(CurrentUserId, userId, AccessId, false, "list_transactions", null, RequestId, ct);
        // Số ảnh / lọc "có ảnh" chỉ khi có thêm quyền xem ảnh
        var withImages = await perms.HasAsync(CurrentUserId, Perm.QuanTriDuLieuGiaoDichAnh, ct);
        return OkResponse(await finance.ListAsync(userId, q, options.CurrentValue.EffectiveMaxPageSize, withImages, ct));
    }

    [HttpGet("users/{userId:guid}/transactions/{id:guid}"), HasPermission(Perm.QuanTriDuLieuGiaoDichXem)]
    public async Task<ActionResult<ApiResponse<TransactionDto>>> Get(Guid userId, Guid id, CancellationToken ct)
    {
        var s = await access.RequireAsync(CurrentUserId, userId, AccessId, false, "view_transaction", id, RequestId, ct);
        var dto = await finance.FindAsync(userId, id, await perms.HasAsync(CurrentUserId, Perm.QuanTriDuLieuGiaoDichAnh, ct), ct);
        if (dto is null)
        {
            await access.RecordAsync(CurrentUserId, userId, s.Id, "view_transaction", "not_found", null, id, RequestId, ct);
            throw AppException.NotFound("Không tìm thấy giao dịch");
        }
        return OkResponse(dto);
    }

    /// <summary>Ảnh của giao dịch (metadata): quyền xem + quyền xem ảnh + phiên hợp lệ; ghi nhật ký.</summary>
    [HttpGet("users/{userId:guid}/transactions/{id:guid}/images"), HasPermission(Perm.QuanTriDuLieuGiaoDichXem), HasPermission(Perm.QuanTriDuLieuGiaoDichAnh)]
    public async Task<ActionResult<ApiResponse<List<TransactionImageDto>>>> Images(Guid userId, Guid id, CancellationToken ct)
    {
        var s = await access.RequireAsync(CurrentUserId, userId, AccessId, Perm.QuanTriDuLieuGiaoDichAnh, "list_images", id, RequestId, ct);
        try { return OkResponse(await images.ListAsync(userId, id, ct)); }
        catch (AppException ex) when (ex.StatusCode == 404)
        {
            await access.RecordAsync(CurrentUserId, userId, s.Id, "list_images", "not_found", null, id, RequestId, ct);
            throw;
        }
    }

    /// <summary>Nội dung một ảnh: kiểm tra lại chủ / giao dịch / đính kèm / phiên mỗi lần đọc, ghi nhật ký từng lượt xem.</summary>
    [HttpGet("users/{userId:guid}/transactions/{id:guid}/images/{attachmentId:guid}"), HasPermission(Perm.QuanTriDuLieuGiaoDichXem), HasPermission(Perm.QuanTriDuLieuGiaoDichAnh)]
    public async Task<IActionResult> Image(Guid userId, Guid id, Guid attachmentId, CancellationToken ct)
    {
        var s = await access.RequireAsync(CurrentUserId, userId, AccessId, Perm.QuanTriDuLieuGiaoDichAnh, "view_image", id, RequestId, ct);
        try
        {
            var (bytes, mime) = await images.OpenAsync(userId, id, attachmentId, ct);
            return ImageResult.Create(Response, bytes, mime);
        }
        catch (AppException ex) when (ex.StatusCode is 404 or 410 or 422)
        {
            await access.RecordAsync(CurrentUserId, userId, s.Id, "view_image", ex.StatusCode == 404 ? "not_found" : "invalid", null, id, RequestId, ct);
            throw;
        }
    }

    /// <summary>Thêm khoản thu / chi thay người dùng: quyền xem + thêm, phiên chế độ ghi, cờ WebData:AdminWriteEnabled, lý do. Id do web sinh (gửi lại không tạo trùng).</summary>
    [HttpPost("users/{userId:guid}/transactions"), HasPermission(Perm.QuanTriDuLieuGiaoDichXem), HasPermission(Perm.QuanTriDuLieuGiaoDichTao)]
    public async Task<ActionResult<ApiResponse<TransactionDto>>> Create(Guid userId, CreateTransactionRequest req, CancellationToken ct)
    {
        var s = await access.RequireAsync(CurrentUserId, userId, AccessId, Perm.QuanTriDuLieuGiaoDichTao, "create_transaction", req.Id, RequestId, ct);
        try
        {
            return OkResponse(await writer.CreateAsync(userId, req, new WriteContext(CurrentUserId, s.Id, req.Reason, RequestId), ct));
        }
        catch (AppException ex) when (ex.StatusCode is 409 or 422)
        {
            await access.RecordAsync(CurrentUserId, userId, s.Id, "create_transaction", ex.StatusCode == 409 ? "conflict" : "invalid", req.Reason, req.Id, RequestId, ct);
            throw;
        }
    }

    /// <summary>Xoá mềm: quyền xem + xoá, phiên chế độ ghi, cờ bật; version + lý do trong BODY (không đưa lý do lên URL).</summary>
    [HttpDelete("users/{userId:guid}/transactions/{id:guid}"), HasPermission(Perm.QuanTriDuLieuGiaoDichXem), HasPermission(Perm.QuanTriDuLieuGiaoDichXoa)]
    public async Task<ActionResult<ApiResponse<bool>>> Delete(Guid userId, Guid id, [FromBody] DeleteTransactionRequest req, CancellationToken ct)
    {
        var s = await access.RequireAsync(CurrentUserId, userId, AccessId, Perm.QuanTriDuLieuGiaoDichXoa, "delete_transaction", id, RequestId, ct);
        try
        {
            await writer.DeleteAsync(userId, id, req, new WriteContext(CurrentUserId, s.Id, req.Reason, RequestId), ct);
            return OkResponse(true);
        }
        catch (AppException ex) when (ex.StatusCode is 404 or 409 or 422)
        {
            var result = ex.StatusCode switch { 404 => "not_found", 409 => "conflict", _ => "invalid" };
            await access.RecordAsync(CurrentUserId, userId, s.Id, "delete_transaction", result, req.Reason, id, RequestId, ct);
            throw;
        }
    }

    /// <summary>Sửa giao dịch đơn giản: cần quyền xem + sửa, phiên chế độ ghi, cờ WebData:AdminWriteEnabled, version và lý do.</summary>
    [HttpPatch("users/{userId:guid}/transactions/{id:guid}"), HasPermission(Perm.QuanTriDuLieuGiaoDichXem), HasPermission(Perm.QuanTriDuLieuGiaoDichSua)]
    public async Task<ActionResult<ApiResponse<TransactionDto>>> Update(Guid userId, Guid id, UpdateTransactionRequest req, CancellationToken ct)
    {
        var s = await access.RequireAsync(CurrentUserId, userId, AccessId, true, "update_transaction", id, RequestId, ct);
        try
        {
            return OkResponse(await writer.UpdateAsync(userId, id, req, new WriteContext(CurrentUserId, s.Id, req.Reason, RequestId), ct));
        }
        catch (AppException ex) when (ex.StatusCode is 404 or 409 or 422)
        {
            var result = ex.StatusCode switch { 404 => "not_found", 409 => "conflict", _ => "invalid" };
            await access.RecordAsync(CurrentUserId, userId, s.Id, "update_transaction", result, req.Reason, id, RequestId, ct);
            throw;
        }
    }

    /// <summary>Nhật ký truy cập dữ liệu (lọc theo chủ dữ liệu / người thực hiện).</summary>
    [HttpGet("audits"), HasPermission(Perm.QuanTriDuLieuNhatKy)]
    public async Task<ActionResult<ApiResponse<PagedResult<DataAuditDto>>>> Audits([FromQuery] Guid? ownerId, [FromQuery] Guid? actorId,
        [FromQuery] int page = 1, [FromQuery] int pageSize = 30, CancellationToken ct = default)
        => OkResponse(await access.AuditsAsync(ownerId, actorId, page, pageSize, ct));
}
