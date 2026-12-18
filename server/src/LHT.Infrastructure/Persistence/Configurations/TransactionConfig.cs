using LHT.Domain.Entities;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;

namespace LHT.Infrastructure.Persistence;

public class TransactionConfig : IEntityTypeConfiguration<Transaction>
{
    public void Configure(EntityTypeBuilder<Transaction> b)
    {
        b.Property(x => x.CurrencyCode).HasMaxLength(10);
        b.HasOne(x => x.Account).WithMany().HasForeignKey(x => x.AccountId);
        b.HasOne<Account>().WithMany().HasForeignKey(x => x.ToAccountId);
        b.HasOne(x => x.Category).WithMany().HasForeignKey(x => x.CategoryId);
        b.HasIndex(x => new { x.UserId, x.OccurredAt });
        b.HasIndex(x => new { x.UserId, x.CategoryId, x.OccurredAt });
        b.HasIndex(x => new { x.UserId, x.AccountId, x.OccurredAt });
        b.HasIndex(x => x.EventId);
        b.HasIndex(x => x.OperationId);
        b.HasIndex(x => x.JarId);
        // Phiên bản sửa phía máy chủ: là concurrency token → lần ghi từ /sync/push (đọc bản cũ trước khi web sửa) không ghi đè
        // âm thầm bản web vừa lưu; EF ném DbUpdateConcurrencyException, SyncService xử lý lại từng bản ghi và trả revision_conflict.
        b.Property(x => x.Revision).HasDefaultValue(0).IsConcurrencyToken();
    }
}
