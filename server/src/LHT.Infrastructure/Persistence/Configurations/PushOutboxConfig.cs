using LHT.Domain.Entities;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;

namespace LHT.Infrastructure.Persistence.Configurations;

public class PushOutboxConfig : IEntityTypeConfiguration<PushOutbox>
{
    public void Configure(EntityTypeBuilder<PushOutbox> b)
    {
        b.Property(x => x.LastError).HasMaxLength(500);
        // Một người nhận chỉ một dòng cho mỗi tin (gửi lại cùng Id tin không thêm dòng)
        b.HasIndex(x => new { x.MessageId, x.RecipientUserId }).IsUnique();
        // Worker chỉ quét việc còn chờ (bảng không phình theo số dòng đã xong)
        b.HasIndex(x => x.NextAttemptAt).HasFilter("[DaGuiLuc] IS NULL AND [BoCuocLuc] IS NULL");
    }
}
