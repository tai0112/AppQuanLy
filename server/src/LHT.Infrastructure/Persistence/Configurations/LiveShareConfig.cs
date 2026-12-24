using LHT.Domain.Entities;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;

namespace LHT.Infrastructure.Persistence;

/// <summary>
/// Chia sẻ vị trí trực tiếp (Map V6) — một dòng / phiên, điểm mới nhất ghi đè tại chỗ (không có bảng lịch sử).
/// Index phục vụ: phiên đang chạy của một người (thay phiên, đăng xuất), của một phòng (quyền theo thành viên), và job hết hạn;
/// unique filtered index theo chủ cho phiên chưa dừng (MAP-01).
/// </summary>
public class LiveShareConfig : IEntityTypeConfiguration<LiveShare>
{
    public void Configure(EntityTypeBuilder<LiveShare> b)
    {
        b.HasOne<Conversation>().WithMany().HasForeignKey(x => x.ConversationId);
        b.HasIndex(x => new { x.UserId, x.StoppedAt }).HasFilter(Cfg.NotDeleted);
        b.HasIndex(x => new { x.ConversationId, x.StoppedAt }).HasFilter("[HoiThoaiId] IS NOT NULL AND [NgayXoa] IS NULL");
        b.HasIndex(x => x.ExpiresAt).HasFilter("[DungLuc] IS NULL AND [NgayXoa] IS NULL");
        // MAP-01: tối đa MỘT phiên chưa dừng, chưa xoá / người — chốt chặn ở CSDL cho mọi tiến trình API (kể cả bản cũ không lấy khoá).
        b.HasIndex(x => x.UserId, LHT.Application.Features.Social.LiveShareService.OpenSessionIndex).IsUnique().HasFilter("[DungLuc] IS NULL AND [NgayXoa] IS NULL");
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
