using System.Text.Json;
using LHT.Api.Common;
using LHT.Application.Common;
using LHT.Application.Features.Weather;
using Microsoft.AspNetCore.Mvc;

namespace LHT.Api.Controllers;

/// <summary>
/// Thời tiết — CHỈ ĐỌC, mọi người dùng đã đăng nhập (không cần quyền quản trị nào). POST để tọa độ không nằm trong URL / nhật ký truy cập IIS.
/// Body: {"latitude": 21.03, "longitude": 105.85}; máy chủ tự làm tròn lại 2 chữ số. Không nhận URL, nhà cung cấp hay danh sách biến từ client.
/// Đường dẫn này không lưu nội dung yêu cầu / phản hồi trong nhật ký API (ApiLogOptions.AlwaysNoBodyPaths).
/// </summary>
[Route("api/v1/weather")]
public class WeatherController(WeatherService weather) : BaseApiController
{
    [HttpPost("forecast")]
    public async Task<ActionResult<ApiResponse<WeatherForecastDto>>> Forecast([FromBody(EmptyBodyBehavior = Microsoft.AspNetCore.Mvc.ModelBinding.EmptyBodyBehavior.Allow)] JsonElement body, CancellationToken ct)
    {
        Response.Headers.CacheControl = "private, no-store";
        if (body.ValueKind != JsonValueKind.Object) throw new AppException(ErrorCodes.Validation, "Thiếu vĩ độ hoặc kinh độ", 400);
        var dto = await weather.GetAsync(CurrentUserId, Number(body, "latitude"), Number(body, "longitude"), ct);
        return OkResponse(dto);
    }

    /// <summary>Chỉ nhận số JSON (không nhận chuỗi, null, NaN); sai kiểu → 400 ở tầng nghiệp vụ.</summary>
    private static double? Number(JsonElement body, string name)
    {
        foreach (var p in body.EnumerateObject())
            if (string.Equals(p.Name, name, StringComparison.OrdinalIgnoreCase))
                return p.Value.ValueKind == JsonValueKind.Number && p.Value.TryGetDouble(out var d) ? d : double.NaN;
        return null;
    }
}
