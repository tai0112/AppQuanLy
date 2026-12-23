using LHT.Api.Common;
using LHT.Application.Common;
using LHT.Application.Features.Files.Uploads;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Options;

namespace LHT.Api.Controllers;

/// <summary>
/// Giới hạn công khai tối thiểu cho client (P0.4): CHỈ các con số người dùng nhìn thấy cạnh ô nhập (ký tự, số ảnh, byte ảnh).
/// Không trả tần suất, hạn mức ngày / lưu trữ, trần giải mã, đường dẫn hay cấu hình vận hành. Client vẫn có bản mặc định cài sẵn
/// (cùng hợp đồng <c>docs/security/public-limits.json</c>, có test đồng bộ ở cả ba nền tảng) — máy chủ vẫn là nơi quyết định.
/// </summary>
[Route("api/v1/limits")]
public class LimitsController(IOptionsMonitor<ContentLimitOptions> content, IOptionsMonitor<UploadOptions> uploads) : BaseApiController
{
    public sealed record PostLimits(int MaxChars, int MaxPhotos, long MaxPhotoBytes, int LocationMaxChars);
    public sealed record TextLimit(int MaxChars);
    public sealed record UploadLimits(long MaxImageBytes);
    public sealed record PublicLimits(int Version, PostLimits Post, TextLimit Comment, TextLimit Message, TextLimit Search, UploadLimits Upload);

    public const int Version = 1;

    public static PublicLimits Build(ContentLimitOptions c, UploadOptions u) => new(
        Version,
        new PostLimits(c.PostMaxChars, c.PostMaxPhotos, c.PostMaxPhotoBytes, c.PostLocationMaxChars),
        new TextLimit(c.CommentMaxChars),
        new TextLimit(c.MessageMaxChars),
        new TextLimit(c.SearchMaxChars),
        new UploadLimits(u.MaxImageBytes));

    [HttpGet]
    public ActionResult<ApiResponse<PublicLimits>> Get() => OkResponse(Build(content.CurrentValue, uploads.CurrentValue));
}
