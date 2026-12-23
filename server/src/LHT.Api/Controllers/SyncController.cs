using LHT.Api.Common;
using LHT.Api.Common.Limits;
using LHT.Application.Common;
using LHT.Application.Features;
using LHT.Application.Features.Sync;
using Microsoft.AspNetCore.Mvc;

namespace LHT.Api.Controllers;

public class SyncController(SyncService sync) : BaseApiController
{
    [HttpPost("push"), RequestPolicy(RequestPolicies.SyncPush)]
    public async Task<ActionResult<ApiResponse<SyncPushResponse>>> Push(SyncPushRequest req, CancellationToken ct)
        => OkResponse(await sync.PushAsync(CurrentUserId, req, ct));

    /// <summary>
    /// Kéo thay đổi. App mới: ?cursor= (lấy từ phản hồi lượt trước, theo thứ tự commit). App cũ: ?since= (mốc giờ). full=true → đầy đủ.
    /// ?limit= (app mới, P1): kéo theo trang, phản hồi có hasMore + cursor của trang; kéo tiếp bằng cursor đó.
    /// </summary>
    [HttpGet("pull"), RequestPolicy(RequestPolicies.SyncPull)]
    public async Task<ActionResult<ApiResponse<SyncPullResponse>>> Pull(
        [FromQuery] DateTimeOffset? since,
        [FromQuery] string? cursor,
        [FromQuery] bool full = false,
        [FromQuery] int? limit = null,
        CancellationToken ct = default)
        => OkResponse(await sync.PullAsync(CurrentUserId, full ? null : since, ct, full ? null : cursor, limit));
}
