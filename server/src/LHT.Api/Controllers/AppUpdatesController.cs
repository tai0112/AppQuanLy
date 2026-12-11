using LHT.Api.Common;
using LHT.Application.Common;
using LHT.Application.Features.AppUpdates;
using LHT.Application.Features.Permissions;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;

namespace LHT.Api.Controllers;

/// <summary>
/// Cập nhật ứng dụng Android phân phối APK trực tiếp (ngoài Google Play).
/// App đọc latest (ẩn danh); quản trị viên có quyền QUAN_TRI.PHAT_HANH_APP tạo → tải APK → công bố (xem scripts/publish-android.sh).
/// File APK phục vụ ở /downloads/... (ngoài /api để middleware nhật ký không đệm cả tệp vào RAM).
/// </summary>
[Route("api/v1/app-updates/android")]
public class AppUpdatesController(AndroidReleaseService releases) : BaseApiController
{
    [HttpGet("latest"), AllowAnonymous]
    public async Task<ActionResult<ApiResponse<AndroidUpdateDto?>>> Latest(CancellationToken ct)
    {
        Response.Headers.CacheControl = "no-cache";
        var latest = await releases.GetLatestAsync(ct);
        return Ok(ApiResponse<AndroidUpdateDto?>.Ok(latest is null ? null : releases.ToDto(latest)));
    }

    [HttpGet("releases"), HasPermission(Perm.QuanTriPhatHanhApp)]
    public async Task<ActionResult<ApiResponse<List<AndroidReleaseListItem>>>> List(CancellationToken ct) => OkResponse(await releases.ListAsync(ct));

    [HttpPost("releases"), HasPermission(Perm.QuanTriPhatHanhApp)]
    public async Task<ActionResult<ApiResponse<AndroidRelease>>> Create(CreateAndroidReleaseRequest req, CancellationToken ct) => OkResponse(await releases.CreateAsync(req, ct));

    /// <summary>Thân request là nguyên tệp APK (Content-Type: application/vnd.android.package-archive), không multipart.
    /// ?abi=arm64-v8a → APK của ABI đó (đã khai báo lúc tạo); bỏ trống → APK universal.</summary>
    [HttpPut("releases/{versionCode:long}/apk"), HasPermission(Perm.QuanTriPhatHanhApp)]
    [RequestSizeLimit(200L * 1024 * 1024)]
    public async Task<ActionResult<ApiResponse<AndroidRelease>>> Upload(long versionCode, [FromQuery] string? abi, CancellationToken ct) =>
        OkResponse(await releases.UploadAsync(versionCode, Request.Body, ct, abi));

    [HttpPost("releases/{versionCode:long}/publish"), HasPermission(Perm.QuanTriPhatHanhApp)]
    public async Task<ActionResult<ApiResponse<AndroidRelease>>> Publish(long versionCode, CancellationToken ct) => OkResponse(await releases.PublishAsync(versionCode, ct));
}

/// <summary>Tải APK: URL riêng cho từng versionCode, nội dung không đổi → cache dài; hỗ trợ Range (tải tiếp).</summary>
[ApiController]
[AllowAnonymous]
[Route("downloads/android")]
public class AppDownloadsController(AndroidReleaseService releases) : ControllerBase
{
    [HttpGet("{versionCode:long}/{fileName}")]
    public async Task<IActionResult> Get(long versionCode, string fileName, CancellationToken ct)
    {
        var path = await releases.ResolveFileAsync(versionCode, fileName, ct);
        if (path is null) return NotFound();
        Response.Headers.CacheControl = "public, max-age=31536000, immutable";
        Response.Headers["X-Content-Type-Options"] = "nosniff";
        return PhysicalFile(path, AndroidReleaseService.ApkMime, fileName, enableRangeProcessing: true);
    }
}
