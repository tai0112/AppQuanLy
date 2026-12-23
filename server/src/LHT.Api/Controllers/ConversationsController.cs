using LHT.Api.Common;
using LHT.Api.Common.Limits;
using LHT.Application.Common;
using LHT.Application.Features;
using LHT.Application.Features.Permissions;
using LHT.Application.Features.Social;
using Microsoft.AspNetCore.Mvc;

namespace LHT.Api.Controllers;

[HasPermission(Perm.TinNhan)]
public class ConversationsController(ChatService chat, RequestLimitGuard limits) : BaseApiController
{
    [HttpGet]
    public async Task<ActionResult<ApiResponse<List<ConversationDto>>>> List(CancellationToken ct) => OkResponse(await chat.ListAsync(CurrentUserId, ct));

    [HttpPost("direct")]
    public async Task<ActionResult<ApiResponse<ConversationDto>>> Direct(CreateDirectRequest req, CancellationToken ct)
        => OkResponse(await chat.GetOrCreateDirectAsync(CurrentUserId, req.UserId, ct));

    [HttpPost("group"), RequestPolicy(RequestPolicies.GroupsWrite)]
    public async Task<ActionResult<ApiResponse<ConversationDto>>> Group(CreateGroupRequest req, CancellationToken ct)
        => OkResponse(await chat.CreateGroupAsync(CurrentUserId, req, ct));

    [HttpGet("{id:guid}")]
    public async Task<ActionResult<ApiResponse<ConversationDto>>> Get(Guid id, CancellationToken ct)
        => OkResponse(await chat.GetAsync(CurrentUserId, id, ct));

    [HttpGet("{id:guid}/members")]
    public async Task<ActionResult<ApiResponse<List<ConversationMemberDto>>>> Members(Guid id, CancellationToken ct)
        => OkResponse(await chat.MembersAsync(CurrentUserId, id, ct));

    [HttpPatch("{id:guid}"), RequestPolicy(RequestPolicies.GroupsWrite)]
    public async Task<ActionResult<ApiResponse<ConversationDto>>> UpdateGroup(Guid id, UpdateGroupRequest req, CancellationToken ct)
        => OkResponse(await chat.UpdateGroupAsync(CurrentUserId, id, req, ct));

    [HttpPost("{id:guid}/members"), RequestPolicy(RequestPolicies.GroupsWrite)]
    public async Task<ActionResult<ApiResponse<ConversationDto>>> AddMembers(Guid id, AddMembersRequest req, CancellationToken ct)
        => OkResponse(await chat.AddMembersAsync(CurrentUserId, id, req, ct));

    [HttpDelete("{id:guid}/members/{userId:guid}")]
    public async Task<ActionResult<ApiResponse<ConversationDto>>> RemoveMember(Guid id, Guid userId, CancellationToken ct)
        => OkResponse(await chat.RemoveMemberAsync(CurrentUserId, id, userId, ct));

    [HttpPost("{id:guid}/leave")]
    public async Task<ActionResult<ApiResponse<bool>>> Leave(Guid id, CancellationToken ct)
    {
        await chat.LeaveGroupAsync(CurrentUserId, id, ct);
        return OkResponse(true);
    }

    [HttpPost("{id:guid}/transfer-owner")]
    public async Task<ActionResult<ApiResponse<ConversationDto>>> TransferOwner(Guid id, TransferOwnerRequest req, CancellationToken ct)
        => OkResponse(await chat.TransferOwnerAsync(CurrentUserId, id, req, ct));

    [HttpPatch("{id:guid}/members/{userId:guid}/role")]
    public async Task<ActionResult<ApiResponse<ConversationDto>>> SetMemberRole(Guid id, Guid userId, SetMemberRoleRequest req, CancellationToken ct)
        => OkResponse(await chat.SetMemberRoleAsync(CurrentUserId, id, userId, req, ct));

    [HttpPatch("{id:guid}/my-notification-settings")]
    public async Task<ActionResult<ApiResponse<bool>>> SetMute(Guid id, MuteConversationRequest req, CancellationToken ct)
    {
        await chat.SetMuteAsync(CurrentUserId, id, req.IsMuted, ct);
        return OkResponse(true);
    }

    [HttpDelete("{id:guid}")]
    public async Task<ActionResult<ApiResponse<bool>>> Disband(Guid id, CancellationToken ct)
    {
        await chat.DisbandGroupAsync(CurrentUserId, id, ct);
        return OkResponse(true);
    }

    [HttpGet("{id:guid}/messages")]
    public async Task<ActionResult<ApiResponse<CursorPage<MessageDto>>>> Messages(Guid id, [FromQuery] DateTimeOffset? before, [FromQuery] int limit = 30, [FromQuery] string? cursor = null, CancellationToken ct = default)
        => OkResponse(await chat.MessagesAsync(CurrentUserId, id, before, cursor, limit, ct));

    [HttpGet("{id:guid}/messages/search")]
    public async Task<ActionResult<ApiResponse<CursorPage<MessageDto>>>> SearchMessages(Guid id, [FromQuery] string q = "", [FromQuery] DateTimeOffset? before = null, [FromQuery] int limit = 30, [FromQuery] string? cursor = null, CancellationToken ct = default)
        => OkResponse(await chat.SearchMessagesAsync(CurrentUserId, id, q, before, cursor, limit, ct));

    [HttpGet("{id:guid}/media")]
    public async Task<ActionResult<ApiResponse<CursorPage<MessageDto>>>> Media(Guid id, [FromQuery] DateTimeOffset? before = null, [FromQuery] int limit = 30, [FromQuery] string? cursor = null, CancellationToken ct = default)
        => OkResponse(await chat.MediaAsync(CurrentUserId, id, before, cursor, limit, ct));

    /// <summary>
    /// Gửi tin (văn bản / ảnh / trả lời / chuyển tiếp) — đường gửi DUY NHẤT (hub SignalR chỉ phát sự kiện). chat.send: 5 / giây và
    /// 60 / phút theo tài khoản, JSON ≤ 32 KiB; chuyển tiếp thêm chat.forward 10 / phút (vẫn tính vào chat.send).
    /// </summary>
    [HttpPost("{id:guid}/messages"), RequestPolicy(RequestPolicies.ChatSend)]
    public async Task<ActionResult<ApiResponse<MessageDto>>> Send(Guid id, SendMessageRequest req, CancellationToken ct)
    {
        if (req.ForwardFromMessageId is not null) limits.Enforce(RequestPolicies.ChatForward, RequestLimitGuard.Who(User, null));
        return OkResponse(await chat.SendAsync(CurrentUserId, id, req, ct));
    }

    /// <summary>Thu hồi với mọi người (chỉ người gửi).</summary>
    [HttpPost("{id:guid}/messages/{messageId:guid}/recall")]
    public async Task<ActionResult<ApiResponse<MessageDto>>> Recall(Guid id, Guid messageId, CancellationToken ct)
        => OkResponse(await chat.RecallAsync(CurrentUserId, id, messageId, ct));

    /// <summary>Xoá phía tôi (chỉ ẩn với chính mình).</summary>
    [HttpPost("{id:guid}/messages/{messageId:guid}/hide")]
    public async Task<ActionResult<ApiResponse<bool>>> Hide(Guid id, Guid messageId, CancellationToken ct)
    {
        await chat.HideAsync(CurrentUserId, id, messageId, ct);
        return OkResponse(true);
    }

    /// <summary>Thả / đổi cảm xúc; kind = null để bỏ.</summary>
    [HttpPut("{id:guid}/messages/{messageId:guid}/reaction"), RequestPolicy(RequestPolicies.Reactions)]
    public async Task<ActionResult<ApiResponse<MessageReactionsDto>>> React(Guid id, Guid messageId, ReactMessageRequest req, CancellationToken ct)
        => OkResponse(await chat.ReactAsync(CurrentUserId, id, messageId, req.Kind, ct));

    [HttpPost("{id:guid}/read")]
    public async Task<ActionResult<ApiResponse<bool>>> Read(Guid id, MarkReadRequest req, CancellationToken ct)
    {
        await chat.MarkReadAsync(CurrentUserId, id, req.MessageId, ct);
        return OkResponse(true);
    }
}
