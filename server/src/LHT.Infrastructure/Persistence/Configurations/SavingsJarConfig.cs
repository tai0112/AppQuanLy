using LHT.Domain.Entities;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;

namespace LHT.Infrastructure.Persistence;

public class SavingsJarConfig : IEntityTypeConfiguration<SavingsJar>
{
    public void Configure(EntityTypeBuilder<SavingsJar> b)
    {
        b.Property(x => x.Name).HasMaxLength(100);
        b.Property(x => x.CurrencyCode).HasMaxLength(10);
        b.Property(x => x.Color).HasMaxLength(9);
        b.Property(x => x.Icon).HasMaxLength(50);
        b.Property(x => x.Note).HasMaxLength(1000);
        b.Property(x => x.ProductUrl).HasMaxLength(1000);
        b.Property(x => x.Priority).HasDefaultValue((byte)2);
        // Danh mục bị xoá cứng không kéo theo hũ (dữ liệu tiền) — app xoá mềm danh mục, hũ hiện "Chưa phân loại".
        b.HasOne<Category>().WithMany().HasForeignKey(x => x.CategoryId).OnDelete(DeleteBehavior.NoAction);
        b.HasIndex(x => x.CompletionOperationId);
        b.Property(x => x.Revision).HasDefaultValue(0);
    }
}
