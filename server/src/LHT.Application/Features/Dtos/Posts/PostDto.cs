using LHT.Domain.Enums;

namespace LHT.Application.Features;

/// <param name="ReactionBreakdown">
/// Số cảm xúc theo từng loại (chỉ loại có ≥ 1), sắp giảm dần theo số lượng. Thêm mới (additive): client cũ bỏ qua;
/// tổng các phần tử luôn bằng <paramref name="ReactionCount"/>.
/// </param>
public sealed record PostDto(
    Guid Id, UserSummary Author, string? Content, PostVisibility Visibility,
    IReadOnlyList<Guid> PhotoFileIds, IReadOnlyList<UserSummary> Tagged,
    EventBrief? Event, string? Location, string? Feeling,
    int ReactionCount, int CommentCount, ReactionKind? MyReaction, DateTimeOffset CreatedAt,
    IReadOnlyList<ReactionCountDto>? ReactionBreakdown = null);

/// <summary>Số cảm xúc của một loại trên một bài.</summary>
public sealed record ReactionCountDto(ReactionKind Kind, int Count);

/// <summary>Một người đã bày tỏ cảm xúc (danh tính tối thiểu).</summary>
public sealed record ReactorItem(UserSummary User, ReactionKind Kind, DateTimeOffset ReactedAt);
