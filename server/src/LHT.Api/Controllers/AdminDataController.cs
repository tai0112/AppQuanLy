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
public class AdminDataController(DataAccessService access, FinanceQueryService finance, TransactionWriteService writer, IOptionsMonitor<WebDataOptions> options)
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
        return OkResponse(await finance.ListAsync(userId, q, options.CurrentValue.EffectiveMaxPageSize, ct));
    }

    [HttpGet("users/{userId:guid}/transactions/{id:guid}"), HasPermission(Perm.QuanTriDuLieuGiaoDichXem)]
    public async Task<ActionResult<ApiResponse<TransactionDto>>> Get(Guid userId, Guid id, CancellationToken ct)
    {
        var s = await access.RequireAsync(CurrentUserId, userId, AccessId, false, "view_transaction", id, RequestId, ct);
        var dto = await finance.FindAsync(userId, id, ct);
        if (dto is null)
        {
            await access.RecordAsync(CurrentUserId, userId, s.Id, "view_transaction", "not_found", null, id, RequestId, ct);
            throw AppException.NotFound("Không tìm thấy giao dịch");
        }
        return OkResponse(dto);
    }

    /// <summary>Sửa giao dịch đơn giản: cần quyền xem + sửa, phiên chế độ sửa, cờ WebData:AdminWriteEnabled, version và lý do.</summary>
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
