using LHT.Domain.Entities;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;

namespace LHT.Infrastructure.Persistence.Configurations;

public class LimitSettingConfig : IEntityTypeConfiguration<LimitSetting>
{
    public void Configure(EntityTypeBuilder<LimitSetting> b)
    {
        b.Property(x => x.SettingKey).HasMaxLength(100);
        b.Property(x => x.Value).HasMaxLength(100);
        b.HasIndex(x => x.SettingKey).IsUnique();
    }
}

public class LimitSettingAuditConfig : IEntityTypeConfiguration<LimitSettingAudit>
{
    public void Configure(EntityTypeBuilder<LimitSettingAudit> b)
    {
        b.Property(x => x.SettingKey).HasMaxLength(100);
        b.Property(x => x.OldValue).HasMaxLength(100);
        b.Property(x => x.NewValue).HasMaxLength(100);
        b.Property(x => x.Reason).HasMaxLength(500);
        b.HasIndex(x => x.CreatedAt);
    }
}

public class RejectionStatConfig : IEntityTypeConfiguration<RejectionStat>
{
    public void Configure(EntityTypeBuilder<RejectionStat> b)
    {
        b.Property(x => x.Code).HasMaxLength(50);
        b.Property(x => x.Area).HasMaxLength(60);
        b.HasIndex(x => new { x.DayKey, x.StatusCode, x.Code, x.Area }).IsUnique();
    }
}
