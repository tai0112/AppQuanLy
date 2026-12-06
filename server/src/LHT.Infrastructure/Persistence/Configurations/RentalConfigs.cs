using LHT.Domain.Entities;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;

namespace LHT.Infrastructure.Persistence;

// Nhà cho thuê: khoá ngoại NO ACTION (xoá mềm / lưu trữ, không xoá dây chuyền), index theo chủ sở hữu / nhà / kỳ / công tơ.

public class RentalPropertyConfig : IEntityTypeConfiguration<RentalProperty>
{
    public void Configure(EntityTypeBuilder<RentalProperty> b)
    {
        b.Property(x => x.Name).HasMaxLength(150);
        b.Property(x => x.Address).HasMaxLength(300);
        b.Property(x => x.CurrencyCode).HasMaxLength(10);
        b.HasIndex(x => new { x.UserId, x.SortOrder });
    }
}

public class RentalFloorConfig : IEntityTypeConfiguration<RentalFloor>
{
    public void Configure(EntityTypeBuilder<RentalFloor> b)
    {
        b.Property(x => x.Name).HasMaxLength(100);
        b.HasOne<RentalProperty>().WithMany().HasForeignKey(x => x.PropertyId).OnDelete(DeleteBehavior.NoAction);
        b.HasIndex(x => new { x.PropertyId, x.SortOrder });
    }
}

public class RentalMeterConfig : IEntityTypeConfiguration<RentalMeter>
{
    public void Configure(EntityTypeBuilder<RentalMeter> b)
    {
        b.Property(x => x.Name).HasMaxLength(100);
        b.Property(x => x.Unit).HasMaxLength(20);
        b.Property(x => x.Serial).HasMaxLength(100);
        b.Property(x => x.RolloverLimit).HasPrecision(18, 3);
        b.HasOne<RentalProperty>().WithMany().HasForeignKey(x => x.PropertyId).OnDelete(DeleteBehavior.NoAction);
        b.HasOne<RentalFloor>().WithMany().HasForeignKey(x => x.FloorId).OnDelete(DeleteBehavior.NoAction);
        b.HasIndex(x => new { x.PropertyId, x.SortOrder });
    }
}

public class RentalReadingConfig : IEntityTypeConfiguration<RentalReading>
{
    public void Configure(EntityTypeBuilder<RentalReading> b)
    {
        b.Property(x => x.Value).HasPrecision(18, 3);
        b.HasOne<RentalMeter>().WithMany().HasForeignKey(x => x.MeterId).OnDelete(DeleteBehavior.NoAction);
        b.HasIndex(x => new { x.MeterId, x.ReadOn });
    }
}

public class RentalTenantConfig : IEntityTypeConfiguration<RentalTenant>
{
    public void Configure(EntityTypeBuilder<RentalTenant> b)
    {
        b.Property(x => x.Name).HasMaxLength(150);
        b.Property(x => x.Phone).HasMaxLength(30);
    }
}

public class RentalOccupancyConfig : IEntityTypeConfiguration<RentalOccupancy>
{
    public void Configure(EntityTypeBuilder<RentalOccupancy> b)
    {
        b.HasOne<RentalTenant>().WithMany().HasForeignKey(x => x.TenantId).OnDelete(DeleteBehavior.NoAction);
        b.HasOne<RentalProperty>().WithMany().HasForeignKey(x => x.PropertyId).OnDelete(DeleteBehavior.NoAction);
        b.HasOne<RentalFloor>().WithMany().HasForeignKey(x => x.FloorId).OnDelete(DeleteBehavior.NoAction);
        b.HasIndex(x => new { x.PropertyId, x.FloorId, x.EffectiveFrom });
    }
}

public class RentalFeeTemplateConfig : IEntityTypeConfiguration<RentalFeeTemplate>
{
    public void Configure(EntityTypeBuilder<RentalFeeTemplate> b)
    {
        b.Property(x => x.Name).HasMaxLength(150);
        b.HasOne<RentalProperty>().WithMany().HasForeignKey(x => x.PropertyId).OnDelete(DeleteBehavior.NoAction);
        b.HasIndex(x => new { x.PropertyId, x.SortOrder });
    }
}

public class RentalPeriodConfig : IEntityTypeConfiguration<RentalPeriod>
{
    public void Configure(EntityTypeBuilder<RentalPeriod> b)
    {
        b.HasOne<RentalProperty>().WithMany().HasForeignKey(x => x.PropertyId).OnDelete(DeleteBehavior.NoAction);
        // Mỗi nhà một kỳ / tháng (app sinh Id tất định từ nhà + tháng → tạo lại / hai máy cùng tạo không nhân bản)
        b.HasIndex(x => new { x.UserId, x.PropertyId, x.Period }).IsUnique().HasFilter("[NgayXoa] IS NULL");
    }
}

public class RentalStatementConfig : IEntityTypeConfiguration<RentalStatement>
{
    public void Configure(EntityTypeBuilder<RentalStatement> b)
    {
        b.Property(x => x.SentChannel).HasMaxLength(50);
        b.HasOne<RentalPeriod>().WithMany().HasForeignKey(x => x.PeriodId).OnDelete(DeleteBehavior.NoAction);
        b.HasOne<RentalTenant>().WithMany().HasForeignKey(x => x.TenantId).OnDelete(DeleteBehavior.NoAction);
        b.HasIndex(x => new { x.PeriodId, x.TenantId });
    }
}

public class RentalBillConfig : IEntityTypeConfiguration<RentalBill>
{
    public void Configure(EntityTypeBuilder<RentalBill> b)
    {
        b.Property(x => x.Supplier).HasMaxLength(150);
        b.Property(x => x.BillNo).HasMaxLength(100);
        b.HasOne<RentalPeriod>().WithMany().HasForeignKey(x => x.PeriodId).OnDelete(DeleteBehavior.NoAction);
        b.HasIndex(x => new { x.PeriodId, x.FeeGroup });
    }
}

public class RentalAllocationConfig : IEntityTypeConfiguration<RentalAllocation>
{
    public void Configure(EntityTypeBuilder<RentalAllocation> b)
    {
        b.HasOne<RentalPeriod>().WithMany().HasForeignKey(x => x.PeriodId).OnDelete(DeleteBehavior.NoAction);
        b.HasIndex(x => x.TransactionId);
        b.HasIndex(x => new { x.TargetType, x.TargetId });
    }
}
