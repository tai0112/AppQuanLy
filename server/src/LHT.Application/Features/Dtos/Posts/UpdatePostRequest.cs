using LHT.Domain.Enums;

namespace LHT.Application.Features;

/// <summary>Sửa bài đã đăng (chỉ tác giả). Gửi trạng thái đầy đủ sau khi sửa; lịch trình / hũ gắn kèm giữ nguyên.</summary>
public sealed record UpdatePostRequest(
    string? Content, PostVisibility Visibility, List<Guid>? AudienceIds, List<Guid>? TagIds,
    List<Guid>? PhotoFileIds, string? Location, string? Feeling);
