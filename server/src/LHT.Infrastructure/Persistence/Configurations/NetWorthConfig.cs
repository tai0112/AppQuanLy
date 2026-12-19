using LHT.Domain.Entities;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;

namespace LHT.Infrastructure.Persistence;

public class NetWorthItemConfig : IEntityTypeConfiguration<NetWorthItem>
{
    public void Configure(EntityTypeBuilder<NetWorthItem> b)
    {
        b.Property(x => x.Name).HasMaxLength(200);
        b.Property(x => x.CurrencyCode).HasMaxLength(10);
        b.Property(x => x.Icon).HasMaxLength(50);
        b.Property(x => x.Color).HasMaxLength(20);
        b.Property(x => x.IncludeInTotal).HasDefaultValue(true);
        b.Property(x => x.CostUnit).HasMaxLength(10);
        b.Property(x => x.CostMode).HasMaxLength(10);
        b.Property(x => x.CostPriceUnit).HasMaxLength(10);
        b.Property(x => x.CostCurrency).HasMaxLength(10);
        b.HasIndex(x => x.UserId);
    }
}

public class NetWorthValuationConfig : IEntityTypeConfiguration<NetWorthValuation>
{
    public void Configure(EntityTypeBuilder<NetWorthValuation> b)
    {
        b.HasIndex(x => new { x.UserId, x.ItemId });
        b.HasIndex(x => new { x.ItemId, x.EffectiveDate });
    }
}

public class NetWorthSnapshotConfig : IEntityTypeConfiguration<NetWorthSnapshot>
{
    public void Configure(EntityTypeBuilder<NetWorthSnapshot> b)
    {
        b.Property(x => x.BaseCurrency).HasMaxLength(10);
        b.Property(x => x.MissingCurrencies).HasMaxLength(100);
        b.HasIndex(x => new { x.UserId, x.SnapshotDate }).IsUnique().HasFilter("[NgayXoa] IS NULL");
    }
}
