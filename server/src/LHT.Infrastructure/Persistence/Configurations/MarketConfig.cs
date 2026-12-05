using LHT.Domain.Entities;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;

namespace LHT.Infrastructure.Persistence;

// Dữ liệu thị trường dùng chung: không có NguoiDungId, không khoá ngoại tới người dùng → xoá tài khoản không đụng tới.

public class MarketInstrumentConfig : IEntityTypeConfiguration<MarketInstrument>
{
    public void Configure(EntityTypeBuilder<MarketInstrument> b)
    {
        b.Property(x => x.Key).HasMaxLength(120).IsRequired();
        b.Property(x => x.Kind).HasMaxLength(10).IsRequired();
        b.Property(x => x.SourceKey).HasMaxLength(30).IsRequired();
        b.Property(x => x.ProductCode).HasMaxLength(60).IsRequired();
        b.Property(x => x.Name).HasMaxLength(200).IsRequired();
        b.Property(x => x.RegionCode).HasMaxLength(30);
        b.Property(x => x.QuoteCurrency).HasMaxLength(10).IsRequired();
        b.Property(x => x.Unit).HasMaxLength(20).IsRequired();
        b.Property(x => x.UnitFactor).HasPrecision(19, 6);
        b.HasIndex(x => x.Key).IsUnique().HasFilter(Cfg.NotDeleted);
    }
}

public class MarketQuoteConfig : IEntityTypeConfiguration<MarketQuote>
{
    public void Configure(EntityTypeBuilder<MarketQuote> b)
    {
        b.Property(x => x.Side).HasMaxLength(20).IsRequired();
        b.Property(x => x.Value).HasPrecision(28, 12);
        b.Property(x => x.SourceRevision).HasMaxLength(60);
        b.Property(x => x.TimestampQuality).HasMaxLength(10).IsRequired();
        b.HasOne<MarketInstrument>().WithMany().HasForeignKey(x => x.InstrumentId);
        b.HasIndex(x => new { x.InstrumentId, x.Side, x.ObservedAt }).IsDescending(false, false, true);
    }
}

public class MarketSourceStatusConfig : IEntityTypeConfiguration<MarketSourceStatus>
{
    public void Configure(EntityTypeBuilder<MarketSourceStatus> b)
    {
        b.Property(x => x.SourceKey).HasMaxLength(30).IsRequired();
        b.Property(x => x.Status).HasMaxLength(10).IsRequired();
        b.Property(x => x.ErrorCode).HasMaxLength(40);
        b.HasIndex(x => x.SourceKey).IsUnique().HasFilter(Cfg.NotDeleted);
    }
}
