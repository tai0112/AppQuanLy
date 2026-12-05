using LHT.Api.Common;
using LHT.Application.Common;
using LHT.Application.Features.MarketPrices;
using Microsoft.AspNetCore.Mvc;

namespace LHT.Api.Controllers;

/// <summary>
/// Thị trường (tỷ giá, vàng, xăng dầu) — CHỈ ĐỌC. Không có API ghi giá hay ghi cấu hình cho người dùng:
/// cấu hình nằm ở máy chủ (MarketPrices trong appsettings), giá do job nền lấy từ nguồn đã duyệt.
/// Kéo làm mới trong app chỉ đọc lại dữ liệu đã lưu trên máy chủ, không gọi nguồn.
/// </summary>
[Route("api/v1/market")]
public class MarketController(MarketQueryService market) : BaseApiController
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
}
