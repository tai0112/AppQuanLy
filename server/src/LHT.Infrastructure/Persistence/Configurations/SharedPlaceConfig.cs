using LHT.Domain.Entities;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;

namespace LHT.Infrastructure.Persistence;

/// <summary>
/// Địa điểm chia sẻ (Map V5) — kho riêng, tách khỏi giao dịch / nơi quen / chuyến đi. Khoá ngoại tới phòng chat / bài viết / tin nhắn
/// (Restrict như mọi bảng: xoá là xoá mềm). Index theo phòng và bài để kiểm quyền + tải lại sau khi kết nối lại.
/// </summary>
public class SharedPlaceConfig : IEntityTypeConfiguration<SharedPlace>
{
    public void Configure(EntityTypeBuilder<SharedPlace> b)
    {
        b.Property(x => x.Name).HasMaxLength(150);
        b.Property(x => x.Address).HasMaxLength(300);
        b.HasOne<Conversation>().WithMany().HasForeignKey(x => x.ConversationId);
        b.HasOne<Post>().WithMany().HasForeignKey(x => x.PostId);
        b.HasOne<Message>().WithMany().HasForeignKey(x => x.MessageId);
        b.HasIndex(x => new { x.ConversationId, x.Kind }).HasFilter(Cfg.NotDeleted);
        b.HasIndex(x => x.PostId).HasFilter("[BaiVietId] IS NOT NULL AND [NgayXoa] IS NULL");
        b.HasIndex(x => x.MessageId).HasFilter("[TinNhanId] IS NOT NULL");
    }
}

public class SharedPlaceOptionConfig : IEntityTypeConfiguration<SharedPlaceOption>
{
    public void Configure(EntityTypeBuilder<SharedPlaceOption> b)
    {
        b.Property(x => x.Name).HasMaxLength(150);
        b.Property(x => x.Address).HasMaxLength(300);
        b.HasOne<SharedPlace>().WithMany().HasForeignKey(x => x.SharedPlaceId);
        b.HasIndex(x => new { x.SharedPlaceId, x.SortOrder });
    }
}

public class SharedPlaceVoteConfig : IEntityTypeConfiguration<SharedPlaceVote>
{
    public void Configure(EntityTypeBuilder<SharedPlaceVote> b)
    {
        b.HasOne<SharedPlace>().WithMany().HasForeignKey(x => x.SharedPlaceId);
        b.HasOne<SharedPlaceOption>().WithMany().HasForeignKey(x => x.OptionId);
        // Một phiếu / người / bình chọn (đổi phiếu = sửa dòng); hai máy bầu cùng lúc → chỉ số duy nhất chặn bản trùng.
        b.HasIndex(x => new { x.SharedPlaceId, x.VoterUserId }).IsUnique().HasFilter(Cfg.NotDeleted);
    }
}

public class SharedPlaceRsvpConfig : IEntityTypeConfiguration<SharedPlaceRsvp>
{
    public void Configure(EntityTypeBuilder<SharedPlaceRsvp> b)
    {
        b.HasOne<SharedPlace>().WithMany().HasForeignKey(x => x.SharedPlaceId);
        b.HasIndex(x => new { x.SharedPlaceId, x.ResponderUserId }).IsUnique().HasFilter(Cfg.NotDeleted);
    }
}
