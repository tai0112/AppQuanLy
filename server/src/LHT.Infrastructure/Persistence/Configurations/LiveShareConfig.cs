using LHT.Domain.Entities;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;

namespace LHT.Infrastructure.Persistence;

/// <summary>
/// Chia sẻ vị trí trực tiếp (Map V6) — một dòng / phiên, điểm mới nhất ghi đè tại chỗ (không có bảng lịch sử).
/// Index phục vụ: phiên đang chạy của một người (thay phiên, đăng xuất), của một phòng (quyền theo thành viên), và job hết hạn.
/// </summary>
public class LiveShareConfig : IEntityTypeConfiguration<LiveShare>
{
    public void Configure(EntityTypeBuilder<LiveShare> b)
    {
        b.HasOne<Conversation>().WithMany().HasForeignKey(x => x.ConversationId);
        b.HasIndex(x => new { x.UserId, x.StoppedAt }).HasFilter(Cfg.NotDeleted);
        b.HasIndex(x => new { x.ConversationId, x.StoppedAt }).HasFilter("[HoiThoaiId] IS NOT NULL AND [NgayXoa] IS NULL");
        b.HasIndex(x => x.ExpiresAt).HasFilter("[DungLuc] IS NULL AND [NgayXoa] IS NULL");
    }
}

public class LiveShareRecipientConfig : IEntityTypeConfiguration<LiveShareRecipient>
{
    public void Configure(EntityTypeBuilder<LiveShareRecipient> b)
    {
        b.HasOne<LiveShare>().WithMany().HasForeignKey(x => x.LiveShareId);
        b.HasIndex(x => new { x.LiveShareId, x.RecipientUserId }).IsUnique().HasFilter(Cfg.NotDeleted);
        b.HasIndex(x => x.RecipientUserId).HasFilter(Cfg.NotDeleted);
    }
}
