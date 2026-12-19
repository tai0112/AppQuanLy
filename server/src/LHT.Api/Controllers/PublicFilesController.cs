using LHT.Application.Features.Files;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;

namespace LHT.Api.Controllers;

/// <summary>
/// Xem ảnh: /files/{id}.
/// - Có token (app gửi header Authorization) → kiểm tra quyền xem như khi tải về (chủ ảnh, tin nhắn chưa thu hồi trong phòng mình,
///   bài viết mình được xem, lịch trình mình tham gia, ảnh đại diện…); không có quyền → 404 (không lộ ảnh có tồn tại).
/// - Không có token: chỉ cho phép khi Files:RequireAuth = false (mặc định, để các bản app cũ chưa gửi token vẫn xem được ảnh).
///   Khi mọi người đã lên bản app mới → đặt Files:RequireAuth = true để chặn hẳn truy cập ẩn danh.
/// Không cho proxy / CDN lưu đệm công khai (ảnh bị thu hồi / xoá không còn xem lại được qua bộ đệm dùng chung).
/// </summary>
[ApiController]
[AllowAnonymous]
[Route("files")]
public class PublicFilesController(FileService files, IConfiguration config) : ControllerBase
{
    [HttpGet("{id:guid}")]
    public async Task<IActionResult> Get(Guid id, CancellationToken ct)
    {
        Guid? me = Guid.TryParse(User.FindFirst("sub")?.Value, out var uid) ? uid : null;
        if (me is null && config.GetValue("Files:RequireAuth", false)) return Unauthorized();

        // Ảnh chứng từ công nợ không bao giờ xem ẩn danh (kể cả khi Files:RequireAuth = false cho app cũ).
        if (me is null && await files.IsDebtOnlyAsync(id, ct)) return NotFound();
        var result = await files.OpenAsync(id, ct);
        if (result is null) return NotFound();
        var (file, content) = result.Value;
        if (me is { } userId && !await files.CanAccessAsync(userId, file, ct))
        {
            await content.DisposeAsync();
            return NotFound();
        }
        Response.Headers.CacheControl = "private, max-age=86400";
        Response.Headers.Vary = "Authorization";
        Response.Headers["X-Content-Type-Options"] = "nosniff";
        return File(content, file.MimeType);
    }
}
