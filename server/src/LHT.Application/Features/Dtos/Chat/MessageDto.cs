using LHT.Domain.Enums;

namespace LHT.Application.Features;

/// <summary>
/// Tin nhắn. Các trường sau <c>ServerReceivedAt</c> là bổ sung (client cũ bỏ qua được).
/// Tin đã thu hồi: <c>IsRecalled</c> = true, <c>Type</c> = chữ, <c>Content</c> = câu thông báo cố định
/// (để client cũ không hiểu cờ thu hồi vẫn chỉ hiện "Tin nhắn đã được thu hồi", không bao giờ thấy nội dung cũ).
/// Tin địa điểm (<c>Type</c> = 4, Map V5): <c>Content</c> là câu dự phòng cố định không chứa địa điểm (app cũ hiện như tin chữ),
/// <c>SharedPlace</c> chỉ có khi người xem còn quyền (null = đã thu hồi / không còn quyền).
/// </summary>
public sealed record MessageDto(
    Guid Id, Guid ConversationId, Guid SenderId, MessageType Type, string? Content,
    Guid? ReplyToMessageId, DateTimeOffset ClientSentAt, DateTimeOffset ServerReceivedAt,
    bool IsRecalled = false, DateTimeOffset? RecalledAt = null, bool IsForwarded = false,
    MessageReplyPreview? ReplyTo = null, IReadOnlyList<MessageReactionCount>? Reactions = null, ReactionKind? MyReaction = null,
    SharedPlaceDto? SharedPlace = null);

/// <summary>Trích dẫn tin gốc khi trả lời — do server dựng (không tin bản chụp của client). Ẩn nội dung nếu gốc đã thu hồi / mình đã xoá phía mình.</summary>
public sealed record MessageReplyPreview(Guid Id, Guid SenderId, MessageType Type, string? Content, bool IsRecalled, bool IsHidden);

public sealed record MessageReactionCount(ReactionKind Kind, int Count);

/// <summary>Sự kiện/ kết quả cảm xúc của một tin: tổng theo từng loại + cảm xúc của chính mình.</summary>
public sealed record MessageReactionsDto(Guid ConversationId, Guid MessageId, IReadOnlyList<MessageReactionCount> Reactions, ReactionKind? MyReaction);

public sealed record ReactMessageRequest(ReactionKind? Kind);
