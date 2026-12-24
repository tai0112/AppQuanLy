using LHT.Api.Common;
using LHT.Api.Common.Limits;
using LHT.Application.Common;
using LHT.Application.Features;
using LHT.Application.Features.Permissions;
using LHT.Application.Features.Social;
using Microsoft.AspNetCore.Mvc;

namespace LHT.Api.Controllers;

/// <summary>
/// Map V6 — chia sẻ vị trí trực tiếp có thời hạn. Mọi lối kiểm quyền / hạn cuối tại máy chủ ngay lúc gọi (xem <see cref="LiveShareService"/>).
/// Toạ độ chỉ đi trong body (không trong URL / query); đường dẫn này không lưu body ở nhật ký API (ApiLogOptions.AlwaysNoBodyPaths).
/// </summary>
[Route("api/v1/live-shares")]
public class LiveSharesController(LiveShareService live) : BaseApiController
{
    /// <summary>Cấu hình hiện hành (bật / tắt, cho phép chạy nền, các thời hạn) — app đọc trước khi mở bảng bắt đầu.</summary>
    [HttpGet("config"), HasPermission(Perm.TinNhan)]
    public ActionResult<ApiResponse<LiveShareConfigDto>> Config() => OkResponse(live.Config());

    /// <summary>Bắt đầu phiên (thay phiên đang chạy nếu có). Gửi lại cùng Id khi phiên còn chạy → trả về phiên đó.</summary>
    [HttpPost, HasPermission(Perm.TinNhan), RequestPolicy(RequestPolicies.LiveWrite)]
    public async Task<ActionResult<ApiResponse<LiveShareDto>>> Start(StartLiveShareRequest req, CancellationToken ct)
        => OkResponse(await live.StartAsync(CurrentUserId, req, ct));

    /// <summary>Gửi điểm mới nhất (ghi đè). 410 = phiên đã dừng / hết hạn → app dừng lấy vị trí ngay.</summary>
    [HttpPut("{id:guid}/point"), HasPermission(Perm.TinNhan), RequestPolicy(RequestPolicies.LivePoint)]
    public async Task<ActionResult<ApiResponse<LiveSharePointResult>>> Point(Guid id, LiveSharePointRequest req, CancellationToken ct)
        => OkResponse(await live.UpdatePointAsync(CurrentUserId, id, req, ct));

    [HttpPost("{id:guid}/pause"), HasPermission(Perm.TinNhan), RequestPolicy(RequestPolicies.LivePoint)]
    public async Task<ActionResult<ApiResponse<LiveShareDto>>> Pause(Guid id, LiveSharePauseRequest req, CancellationToken ct)
        => OkResponse(await live.PauseAsync(CurrentUserId, id, req.Reason, ct));

    /// <summary>Dừng (idempotent — app gửi lại khi có mạng sau khi bấm Dừng lúc offline). Không gắn giới hạn tần suất: dừng luôn phải qua.</summary>
    [HttpPost("{id:guid}/stop"), HasPermission(Perm.TinNhan)]
    public async Task<ActionResult<ApiResponse<bool>>> Stop(Guid id, CancellationToken ct)
    {
        await live.StopAsync(CurrentUserId, id, ct);
        return OkResponse(true);
    }

    [HttpGet("mine"), HasPermission(Perm.TinNhan)]
    public async Task<ActionResult<ApiResponse<List<LiveShareDto>>>> Mine(CancellationToken ct)
        => OkResponse(await live.MineAsync(CurrentUserId, ct));

    /// <summary>Phiên người khác đang chia sẻ với mình (tải lại khi mở phòng / bản đồ / kết nối lại).</summary>
    [HttpGet("visible"), HasPermission(Perm.TinNhan)]
    public async Task<ActionResult<ApiResponse<List<LiveShareDto>>>> Visible([FromQuery] Guid? conversationId, CancellationToken ct)
        => OkResponse(await live.VisibleAsync(CurrentUserId, conversationId, ct));

    [HttpGet("{id:guid}"), HasPermission(Perm.TinNhan)]
    public async Task<ActionResult<ApiResponse<LiveShareDto>>> Get(Guid id, CancellationToken ct)
        => OkResponse(await live.GetAsync(CurrentUserId, id, ct));
}
