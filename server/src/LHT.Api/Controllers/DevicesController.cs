using LHT.Api.Common;
using LHT.Application.Abstractions;
using LHT.Application.Common;
using LHT.Domain.Entities;
using LHT.Domain.Enums;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;

namespace LHT.Api.Controllers;

[Authorize]
[Route("api/v1/devices")]
public class DevicesController(IAppDbContext db) : BaseApiController
{
    public sealed record PushTokenRequest(string FcmToken, DevicePlatform Platform, string? Name = null, string? AppVersion = null);
    public sealed record RemovePushTokenRequest(string? FcmToken = null);

    [HttpPost("push-token")]
    public async Task<ActionResult<ApiResponse<bool>>> RegisterPushToken(PushTokenRequest req, CancellationToken ct)
    {
        var token = req.FcmToken?.Trim();
        if (string.IsNullOrEmpty(token) || token.Length > 500)
            throw AppException.Validation(new { fcmToken = "Token thiết bị không hợp lệ" });

        // Thu hồi token này khỏi mọi tài khoản khác trên cùng thiết bị (đổi tài khoản không rò thông báo cũ).
        var others = await db.Set<Device>().Where(d => d.FcmToken == token && d.UserId != CurrentUserId).ToListAsync(ct);
        foreach (var o in others) o.FcmToken = null;

        var existing = await db.Set<Device>().FirstOrDefaultAsync(d => d.UserId == CurrentUserId && d.FcmToken == token, ct);
        if (existing is null)
        {
            db.Set<Device>().Add(new Device
            {
                Id = Guid.CreateVersion7(),
                UserId = CurrentUserId,
                Platform = Enum.IsDefined(req.Platform) ? req.Platform : DevicePlatform.Android,
                FcmToken = token,
                Name = req.Name,
                AppVersion = req.AppVersion,
            });
        }
        else
        {
            existing.Platform = Enum.IsDefined(req.Platform) ? req.Platform : existing.Platform;
            existing.Name = req.Name ?? existing.Name;
            existing.AppVersion = req.AppVersion ?? existing.AppVersion;
        }
        await db.SaveChangesAsync(ct);
        return OkResponse(true);
    }

    [HttpDelete("push-token")]
    public async Task<ActionResult<ApiResponse<bool>>> UnregisterPushToken([FromQuery] string? fcmToken, [FromBody] RemovePushTokenRequest? req, CancellationToken ct)
    {
        var token = (fcmToken ?? req?.FcmToken)?.Trim();
        if (string.IsNullOrEmpty(token)) return OkResponse(false); // Chỉ thu hồi đúng thiết bị hiện tại, không xoá token máy khác.
        var list = await db.Set<Device>().Where(d => d.UserId == CurrentUserId && d.FcmToken == token).ToListAsync(ct);
        foreach (var d in list) d.FcmToken = null;
        if (list.Count > 0) await db.SaveChangesAsync(ct);
        return OkResponse(true);
    }
}
