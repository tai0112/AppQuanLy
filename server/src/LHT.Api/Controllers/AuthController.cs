using LHT.Api.Common;
using LHT.Api.Common.Limits;
using LHT.Application.Common;
using LHT.Application.Features;
using LHT.Application.Features.Auth;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;

namespace LHT.Api.Controllers;

/// <summary>
/// API ẩn danh (P1): mỗi thao tác một chính sách riêng theo IP (RequestLimits:Policies:auth.*), body nhỏ; đăng nhập sai bị TẠM GIÃN
/// (<see cref="LoginThrottle"/>), không khoá vĩnh viễn; câu báo không phân biệt "không có tài khoản" với "sai mật khẩu".
/// Khôi phục mật khẩu: hệ thống CHƯA có API quên mật khẩu (quản trị đặt lại) — chính sách 3 / 15 phút chưa áp dụng (N/A).
/// </summary>
[AllowAnonymous]
public class AuthController(AuthService auth, LoginThrottle throttle) : BaseApiController
{
    private string Ip => HttpContext.Connection.RemoteIpAddress?.ToString() ?? "unknown";

    [HttpPost("register"), RequestPolicy(RequestPolicies.AuthRegister)]
    public async Task<ActionResult<ApiResponse<AuthResponse>>> Register(RegisterRequest req, CancellationToken ct)
        => OkResponse(await auth.RegisterAsync(req, ct));

    [HttpPost("login"), RequestPolicy(RequestPolicies.AuthLogin)]
    public async Task<ActionResult<ApiResponse<AuthResponse>>> Login(LoginRequest req, CancellationToken ct)
    {
        var login = req.Login ?? "";
        if (throttle.Check(login, Ip) is { } wait) throw wait;
        try
        {
            var res = await auth.LoginAsync(req, ct);
            throttle.Succeeded(login, Ip);
            return OkResponse(res);
        }
        catch (AppException e) when (e.StatusCode == 401)
        {
            throttle.Failed(login, Ip);
            throw;
        }
    }

    [HttpPost("refresh"), RequestPolicy(RequestPolicies.AuthSession)]
    public async Task<ActionResult<ApiResponse<AuthResponse>>> Refresh(RefreshRequest req, CancellationToken ct)
        => OkResponse(await auth.RefreshAsync(req.RefreshToken, ct));

    [HttpPost("logout"), RequestPolicy(RequestPolicies.AuthSession)]
    public async Task<ActionResult<ApiResponse<bool>>> Logout(RefreshRequest req, CancellationToken ct)
    {
        await auth.LogoutAsync(req.RefreshToken, ct);
        return OkResponse(true);
    }
}
