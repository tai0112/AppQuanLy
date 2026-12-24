using LHT.Api.Common;
using LHT.Api.Common.Limits;
using LHT.Application.Common;
using LHT.Application.Features;
using LHT.Application.Features.Permissions;
using LHT.Application.Features.Social;
using LHT.Domain.Enums;
using Microsoft.AspNetCore.Mvc;

namespace LHT.Api.Controllers;

/// <summary>
/// Map V5 — địa điểm chia sẻ (ghim tĩnh, điểm hẹn, bình chọn, địa điểm chung, check-in, bản đồ bạn bè). Mọi lối kiểm thành viên /
/// quyền xem bài / chặn ngay tại máy chủ (xem <see cref="SharedPlaceService"/>). Không có chia sẻ vị trí trực tiếp (V6).
/// </summary>
[Route("api/v1/shared-places")]
public class SharedPlacesController(SharedPlaceService places) : BaseApiController
{
    /// <summary>Gửi ghim tĩnh vào phòng chat (tạo một tin loại 4 — app cũ hiện câu dự phòng).</summary>
    [HttpPost("conversations/{conversationId:guid}/pin"), HasPermission(Perm.TinNhan), RequestPolicy(RequestPolicies.ChatSend)]
    public async Task<ActionResult<ApiResponse<MessageDto>>> Pin(Guid conversationId, SharePlaceRequest req, CancellationToken ct)
        => OkResponse(await places.SharePinAsync(CurrentUserId, conversationId, req, ct));

    [HttpPost("conversations/{conversationId:guid}/meeting"), HasPermission(Perm.TinNhan), RequestPolicy(RequestPolicies.ChatSend)]
    public async Task<ActionResult<ApiResponse<MessageDto>>> Meeting(Guid conversationId, SharePlaceRequest req, CancellationToken ct)
        => OkResponse(await places.CreateMeetingAsync(CurrentUserId, conversationId, req, ct));

    [HttpPost("conversations/{conversationId:guid}/vote"), HasPermission(Perm.TinNhan), RequestPolicy(RequestPolicies.ChatSend)]
    public async Task<ActionResult<ApiResponse<MessageDto>>> Vote(Guid conversationId, SharePlaceRequest req, CancellationToken ct)
        => OkResponse(await places.CreateVoteAsync(CurrentUserId, conversationId, req, ct));

    /// <summary>Thêm vào danh sách "Địa điểm chung" của phòng (không tạo tin nhắn).</summary>
    [HttpPost("conversations/{conversationId:guid}/places"), HasPermission(Perm.TinNhan), RequestPolicy(RequestPolicies.GroupsWrite)]
    public async Task<ActionResult<ApiResponse<SharedPlaceDto>>> AddGroupPlace(Guid conversationId, SharePlaceRequest req, CancellationToken ct)
        => OkResponse(await places.AddGroupPlaceAsync(CurrentUserId, conversationId, req, ct));

    /// <summary>Địa điểm còn hiệu lực trong phòng (tải lại sau khi mở phòng / kết nối lại). kind = 5 → danh sách địa điểm chung.</summary>
    [HttpGet("conversations/{conversationId:guid}"), HasPermission(Perm.TinNhan)]
    public async Task<ActionResult<ApiResponse<List<SharedPlaceDto>>>> ListForConversation(Guid conversationId, [FromQuery] SharedPlaceKind? kind, CancellationToken ct)
        => OkResponse(await places.ListForConversationAsync(CurrentUserId, conversationId, kind, ct));

    [HttpGet("{id:guid}"), HasPermission(Perm.TinNhan)]
    public async Task<ActionResult<ApiResponse<SharedPlaceDto>>> Get(Guid id, CancellationToken ct)
        => OkResponse(await places.GetAsync(CurrentUserId, id, ct));

    [HttpPatch("{id:guid}/meeting"), HasPermission(Perm.TinNhan), RequestPolicy(RequestPolicies.GroupsWrite)]
    public async Task<ActionResult<ApiResponse<SharedPlaceDto>>> UpdateMeeting(Guid id, UpdateMeetingRequest req, CancellationToken ct)
        => OkResponse(await places.UpdateMeetingAsync(CurrentUserId, id, req, ct));

    [HttpPut("{id:guid}/rsvp"), HasPermission(Perm.TinNhan), RequestPolicy(RequestPolicies.Reactions)]
    public async Task<ActionResult<ApiResponse<SharedPlaceDto>>> Rsvp(Guid id, RsvpRequest req, CancellationToken ct)
        => OkResponse(await places.RsvpAsync(CurrentUserId, id, req.Status, ct));

    [HttpPut("{id:guid}/vote"), HasPermission(Perm.TinNhan), RequestPolicy(RequestPolicies.Reactions)]
    public async Task<ActionResult<ApiResponse<SharedPlaceDto>>> CastVote(Guid id, CastVoteRequest req, CancellationToken ct)
        => OkResponse(await places.CastVoteAsync(CurrentUserId, id, req.OptionId, ct));

    [HttpPost("{id:guid}/options"), HasPermission(Perm.TinNhan), RequestPolicy(RequestPolicies.GroupsWrite)]
    public async Task<ActionResult<ApiResponse<SharedPlaceDto>>> AddOption(Guid id, PlaceInput req, CancellationToken ct)
        => OkResponse(await places.AddVoteOptionAsync(CurrentUserId, id, req, ct));

    [HttpPost("{id:guid}/close"), HasPermission(Perm.TinNhan)]
    public async Task<ActionResult<ApiResponse<SharedPlaceDto>>> Close(Guid id, CancellationToken ct)
        => OkResponse(await places.CloseVoteAsync(CurrentUserId, id, ct));

    /// <summary>Thu hồi / xoá (người tạo, hoặc trưởng nhóm / quản trị viên với địa điểm trong nhóm).</summary>
    [HttpDelete("{id:guid}"), HasPermission(Perm.TinNhan)]
    public async Task<ActionResult<ApiResponse<bool>>> Revoke(Guid id, CancellationToken ct)
    {
        await places.RevokeAsync(CurrentUserId, id, ct);
        return OkResponse(true);
    }

    /// <summary>Gắn / đổi check-in của bài (chỉ tác giả). Người xem = quyền xem bài hiện tại.</summary>
    [HttpPut("posts/{postId:guid}/checkin"), HasPermission(Perm.BaiViet), RequestPolicy(RequestPolicies.PostsWrite)]
    public async Task<ActionResult<ApiResponse<SharedPlaceDto>>> SetCheckIn(Guid postId, SharePlaceRequest req, CancellationToken ct)
        => OkResponse(await places.SetCheckInAsync(CurrentUserId, postId, req, ct));

    [HttpDelete("posts/{postId:guid}/checkin"), HasPermission(Perm.BaiViet)]
    public async Task<ActionResult<ApiResponse<bool>>> RemoveCheckIn(Guid postId, CancellationToken ct)
    {
        await places.RemoveCheckInAsync(CurrentUserId, postId, ct);
        return OkResponse(true);
    }

    /// <summary>Bản đồ bạn bè: chỉ địa điểm bạn bè chủ động chia sẻ với mình (không lấy từ lịch sử tài chính).</summary>
    [HttpGet("friends-map"), HasPermission(Perm.BanBe)]
    public async Task<ActionResult<ApiResponse<List<FriendMapItemDto>>>> FriendsMap(CancellationToken ct)
        => OkResponse(await places.FriendMapAsync(CurrentUserId, ct));
}
