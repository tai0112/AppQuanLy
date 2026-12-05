using LHT.Api.Common;
using LHT.Application.Common;
using LHT.Application.Features.MarketPrices;
using Microsoft.AspNetCore.Mvc;

namespace LHT.Api.Controllers;

/// <summary>
/// Thị trường (tỷ giá, vàng, xăng dầu) — CHỈ ĐỌC. Không có API ghi giá hay ghi cấu hình cho người dùng:
/// cấu hình nằm ở máy chủ (MarketPrices trong appsettings), giá do job nền lấy từ nguồn đã duyệt.
/// Kéo làm mới trong app chỉ đọc lại dữ liệu đã lưu trên máy chủ, không gọi nguồn.
/// Nút "Lấy giá ngay" (POST refresh) gọi nguồn tự động ngay, mỗi nguồn cách lần trước tối thiểu ManualCooldownMinutes.
/// </summary>
[Route("api/v1/market")]
public class MarketController(MarketQueryService market, MarketManualEntryService manual, LHT.Application.Abstractions.ICurrentUser user) : BaseApiController
{
    /// <summary>Cấu hình công bố: nhóm, mã theo thứ tự, nguồn, loại giá, khối trang chủ, phiên bản.</summary>
    [HttpGet("config")]
    public async Task<ActionResult<ApiResponse<MarketConfigDto>>> Config(CancellationToken ct) => OkResponse(await market.GetConfigAsync(ct));

    /// <summary>Giá mới nhất (kèm kỳ trước) — theo nhóm hoặc danh sách id (tối đa 100, chỉ trong phạm vi công bố).</summary>
    [HttpGet("latest")]
    public async Task<ActionResult<ApiResponse<MarketLatestDto>>> Latest([FromQuery] string? kind, [FromQuery] string? ids, CancellationToken ct)
    {
        if (kind is not null && !MarketKinds.All.Contains(kind)) throw new AppException(ErrorCodes.Validation, "Nhóm không hợp lệ");
        var list = string.IsNullOrWhiteSpace(ids) ? null : ids.Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
        if (list is { Length: > 100 }) throw new AppException(ErrorCodes.Validation, "Tối đa 100 mã mỗi lần");
        return OkResponse(await market.GetLatestAsync(kind, list, ct));
    }

    /// <summary>Lịch sử điểm giá thật: days = 7 / 30 / 90 / 365.</summary>
    [HttpGet("history/{id}")]
    public async Task<ActionResult<ApiResponse<MarketHistoryDto>>> History(string id, [FromQuery] string? side, [FromQuery] int days = 30, CancellationToken ct = default)
    {
        var h = await market.GetHistoryAsync(id, side, days, ct) ?? throw new AppException(ErrorCodes.NotFound, "Không có mã giá này", 404);
        return OkResponse(h);
    }

    /// <summary>Tình trạng từng nguồn: lần lấy thành công, dữ liệu cũ, lần thử kế tiếp.</summary>
    [HttpGet("status")]
    public async Task<ActionResult<ApiResponse<List<MarketSourceStatusDto>>>> Status(CancellationToken ct) => OkResponse(await market.GetStatusAsync(ct));

    public sealed record RefreshSourceDto(string Source, string Status, int Inserted, string? ErrorCode, DateTimeOffset? NextAt);

    /// <summary>
    /// "Lấy giá ngay": lấy lại các nguồn tự động (tỷ giá) ngay, không chờ lịch. Nguồn vừa lấy trong ManualCooldownMinutes thì bỏ qua và trả
    /// NextAt (thời điểm bấm lại được). Nguồn nhập tay (vàng / xăng) không có gì để lấy. Lịch tự động tính lại từ lần lấy này.
    /// </summary>
    [HttpPost("refresh")]
    public async Task<ActionResult<ApiResponse<List<RefreshSourceDto>>>> Refresh([FromServices] MarketRefreshService refresh, CancellationToken ct)
    {
        var results = await refresh.RunAsync(ct, mode: MarketRefreshService.Mode.Manual);
        return OkResponse(results.Select(r => new RefreshSourceDto(r.Source, r.Status, r.Inserted, r.ErrorCode, r.NextAt)).ToList());
    }

    /// <summary>Quản trị: danh mục sản phẩm vàng / xăng dầu do máy chủ cấu hình kèm giá gần nhất, để nhập bảng giá mới.</summary>
    [HttpGet("admin/entry")]
    [HasPermission(LHT.Application.Features.Permissions.Perm.QuanTriGiaThiTruong)]
    public async Task<ActionResult<ApiResponse<ManualFormDto>>> AdminEntry([FromQuery] string kind, CancellationToken ct)
        => OkResponse(await manual.GetFormAsync(kind, ct));

    /// <summary>
    /// Quản trị: nhập bảng giá theo công bố chính thức (chỉ sản phẩm trong danh mục cấu hình). Giá lệch nhiều so với lần trước
    /// → không lưu, trả danh sách để xác nhận lại (gửi lại với confirmDeviation = true).
    /// </summary>
    [HttpPost("admin/quotes")]
    [HasPermission(LHT.Application.Features.Permissions.Perm.QuanTriGiaThiTruong)]
    public async Task<ActionResult<ApiResponse<ManualEntryResult>>> AdminQuotes([FromBody] ManualEntryRequest req, CancellationToken ct)
        => OkResponse(await manual.SubmitAsync(req, user.RequireUserId(), ct));
}
