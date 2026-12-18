using LHT.Domain.Entities;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;

namespace LHT.Infrastructure.Persistence.Configurations;

public class DataAccessSessionConfig : IEntityTypeConfiguration<DataAccessSession>
{
    public void Configure(EntityTypeBuilder<DataAccessSession> b)
    {
        b.Property(x => x.Module).HasMaxLength(40).IsRequired();
        b.Property(x => x.Mode).HasMaxLength(10).IsRequired();
        b.Property(x => x.Reason).HasMaxLength(500).IsRequired();
        b.Property(x => x.IpAddress).HasMaxLength(64);
        b.HasIndex(x => new { x.ActorUserId, x.OwnerUserId, x.ExpiresAt });
    }
}

public class DataAccessAuditConfig : IEntityTypeConfiguration<DataAccessAudit>
{
    public void Configure(EntityTypeBuilder<DataAccessAudit> b)
    {
        b.Property(x => x.Action).HasMaxLength(40).IsRequired();
        b.Property(x => x.TargetType).HasMaxLength(40);
        b.Property(x => x.Result).HasMaxLength(20).IsRequired();
        b.Property(x => x.Reason).HasMaxLength(500);
        b.Property(x => x.BeforeJson).HasMaxLength(2000);
        b.Property(x => x.AfterJson).HasMaxLength(2000);
        b.Property(x => x.RequestId).HasMaxLength(100);
        b.HasIndex(x => new { x.OwnerUserId, x.CreatedAt });
        b.HasIndex(x => new { x.ActorUserId, x.CreatedAt });
        b.HasIndex(x => x.TargetId);
    }
}
