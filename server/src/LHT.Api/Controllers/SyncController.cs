using LHT.Api.Common;
using LHT.Application.Common;
using LHT.Application.Features;
using LHT.Application.Features.Sync;
using Microsoft.AspNetCore.Mvc;

namespace LHT.Api.Controllers;

public class SyncController(SyncService sync) : BaseApiController
{
    [HttpPost("push")]
    public async Task<ActionResult<ApiResponse<SyncPushResponse>>> Push(SyncPushRequest req, CancellationToken ct)
        => OkResponse(await sync.PushAsync(CurrentUserId, req, ct));

    /// <summary>
    /// Kéo thay đổi. App mới: ?cursor= (lấy từ phản hồi lượt trước, theo thứ tự commit). App cũ: ?since= (mốc giờ). full=true → đầy đủ.
    /// </summary>
    [HttpGet("pull")]
    public async Task<ActionResult<ApiResponse<SyncPullResponse>>> Pull(
        [FromQuery] DateTimeOffset? since,
        [FromQuery] string? cursor,
        [FromQuery] bool full = false,
        CancellationToken ct = default)
        => OkResponse(await sync.PullAsync(CurrentUserId, full ? null : since, ct, full ? null : cursor));
}
