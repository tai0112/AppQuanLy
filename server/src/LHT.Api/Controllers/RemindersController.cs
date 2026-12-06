using LHT.Api.Common;
using LHT.Application.Common;
using LHT.Application.Features.Reminders;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;

namespace LHT.Api.Controllers;

/// <summary>Cấu hình nhắc chung cho mọi người dùng (chỉ đọc; quản trị sửa appsettings "Reminders").</summary>
public class RemindersController(ReminderConfig config) : BaseApiController
{
    /// <summary>Không cần đăng nhập: chế độ khách / chưa đăng nhập vẫn dùng chung cấu hình.</summary>
    [AllowAnonymous]
    [HttpGet("config")]
    public ActionResult<ApiResponse<ReminderConfigDto>> Config() => OkResponse(config.Current);
}
