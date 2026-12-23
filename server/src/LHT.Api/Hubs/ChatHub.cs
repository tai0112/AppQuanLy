using LHT.Api.Common.Limits;
using LHT.Application.Features.Social;
using Microsoft.AspNetCore.SignalR;

namespace LHT.Api.Hubs;

/// <summary>
/// Hub chat CHỈ phát sự kiện (vào / rời nhóm phòng, "đang gõ"). Gửi tin luôn qua REST POST /api/v1/conversations/{id}/messages
/// (giới hạn chat.send, kiểm tra quyền, lưu rồi mới phát MessageReceived theo nhóm user:{id}) — hub không có phương thức gửi tin.
/// Quyền được kiểm tra trước khi vào nhóm và trước MỖI sự kiện "đang gõ"; người bị xoá khỏi nhóm được gỡ khỏi nhóm realtime
/// (<see cref="ChatConnectionRegistry"/>). Tần suất theo tài khoản qua <see cref="ChatHubLimitFilter"/>.
/// </summary>
public class ChatHub(ChatService chat, ChatConnectionRegistry connections) : AppHub
{
    public override async Task OnConnectedAsync()
    {
        connections.Add(UserId, Context.ConnectionId);
        await base.OnConnectedAsync();
    }

    public override Task OnDisconnectedAsync(Exception? exception)
    {
        connections.Remove(UserId, Context.ConnectionId);
        return base.OnDisconnectedAsync(exception);
    }

    [HubRatePolicy(RequestPolicies.ChatJoin)]
    public async Task JoinConversation(Guid conversationId)
    {
        await chat.EnsureMemberAsync(UserId, conversationId, Context.ConnectionAborted);
        await Groups.AddToGroupAsync(Context.ConnectionId, HubGroups.Conversation(conversationId));
    }

    public Task LeaveConversation(Guid conversationId)
        => Groups.RemoveFromGroupAsync(Context.ConnectionId, HubGroups.Conversation(conversationId));

    /// <summary>
    /// "Đang gõ": tối đa 2 sự kiện / giây / tài khoản (vượt → bỏ, không lỗi, không ngắt kết nối). Không còn là thành viên → bỏ và gỡ
    /// kết nối khỏi nhóm phòng. Chỉ phát cho các kết nối khác trong nhóm phòng.
    /// </summary>
    [HubRatePolicy(RequestPolicies.ChatTyping, DropWhenLimited = true)]
    public async Task Typing(Guid conversationId, bool isTyping)
    {
        if (!await chat.IsMemberAsync(UserId, conversationId, Context.ConnectionAborted))
        {
            await Groups.RemoveFromGroupAsync(Context.ConnectionId, HubGroups.Conversation(conversationId));
            return;
        }
        await Clients.OthersInGroup(HubGroups.Conversation(conversationId)).SendAsync("Typing", new { conversationId, userId = UserId, isTyping });
    }
}
