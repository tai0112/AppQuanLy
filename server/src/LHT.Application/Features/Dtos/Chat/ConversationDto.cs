using LHT.Domain.Enums;

namespace LHT.Application.Features;

public sealed record ConversationMemberDto(
    Guid Id, string Username, string DisplayName, Guid? AvatarFileId, bool IsOnline, DateTimeOffset? LastSeenAt, MemberRole Role);

public sealed record ConversationDto(
    Guid Id, ConversationType Type, string? Name, Guid? AvatarFileId,
    IReadOnlyList<UserSummary> Members, MessageDto? LastMessage, int UnreadCount, DateTimeOffset? LastMessageAt,
    MemberRole? MyRole = null, bool IsMuted = false, IReadOnlyList<ConversationMemberDto>? GroupMembers = null);

public sealed record UpdateGroupRequest(string? Name, Guid? AvatarFileId = null, bool ClearAvatar = false);
public sealed record AddMembersRequest(List<Guid>? MemberIds);
public sealed record TransferOwnerRequest(Guid NewOwnerUserId);
public sealed record MuteConversationRequest(bool IsMuted);
public sealed record SetMemberRoleRequest(MemberRole Role);
