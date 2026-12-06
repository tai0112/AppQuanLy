using LHT.Domain.Enums;

namespace LHT.Application.Features;

/// <param name="Id">Mã tin do app sinh (ổn định qua các lần gửi lại) — khoá idempotency.</param>
/// <param name="ForwardFromMessageId">Chuyển tiếp: server tự lấy loại + nội dung từ tin nguồn (sau khi kiểm tra quyền), bỏ qua Content/Type của client.</param>
public sealed record SendMessageRequest(Guid Id, MessageType Type, string? Content, Guid? ReplyToMessageId, DateTimeOffset? ClientSentAt,
    Guid? ForwardFromMessageId = null);
