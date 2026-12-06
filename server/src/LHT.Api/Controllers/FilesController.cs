using LHT.Api.Common;
using LHT.Application.Common;
using LHT.Application.Features;
using LHT.Application.Features.Files;
using Microsoft.AspNetCore.Mvc;

namespace LHT.Api.Controllers;

public class FilesController(FileService files) : BaseApiController
{
    [HttpPost]
    [RequestSizeLimit(FileService.MaxSize + 1024 * 1024)]
    public async Task<ActionResult<ApiResponse<FileDto>>> Upload([FromForm] IFormFile file, [FromForm] Guid? id, CancellationToken ct)
    {
        await using var stream = file.OpenReadStream();
        return OkResponse(await files.UploadAsync(CurrentUserId, id, stream, file.FileName, file.ContentType, file.Length, ct));
    }

    /// <summary>
    /// Tải ảnh về máy qua kênh đã xác thực: kiểm tra quyền xem (tin nhắn / bài viết / lịch trình / chặn) tại server.
    /// Tên file trung tính (không chứa nội dung chat / vị trí), không cho trình duyệt / proxy lưu đệm.
    /// </summary>
    [HttpGet("{id:guid}/download")]
    public async Task<IActionResult> Download(Guid id, CancellationToken ct)
    {
        var (_, bytes, mime) = await files.OpenForDownloadAsync(CurrentUserId, id, ct);
        Response.Headers.CacheControl = "private, no-store";
        Response.Headers["X-Content-Type-Options"] = "nosniff";
        var ext = mime switch { "image/png" => ".png", "image/gif" => ".gif", "image/webp" => ".webp", "image/heic" => ".heic", _ => ".jpg" };
        return File(bytes, mime, $"LinTin_{DateTime.UtcNow:yyyyMMdd_HHmmss}{ext}");
    }
}
