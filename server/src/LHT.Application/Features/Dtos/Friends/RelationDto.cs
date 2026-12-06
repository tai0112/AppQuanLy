namespace LHT.Application.Features;

/// <summary>
/// Quan hệ chuẩn (canonical) giữa mình và một người: none / outgoing / incoming / friend / blocked (mình đã chặn) / self.
/// Người bị chặn luôn thấy "none" — không tiết lộ ai chặn ai.
/// </summary>
public sealed record RelationDto(Guid UserId, string Relation, Guid? FriendshipId);
