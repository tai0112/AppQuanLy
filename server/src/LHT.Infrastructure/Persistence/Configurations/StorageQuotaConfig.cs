using LHT.Domain.Entities;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;

namespace LHT.Infrastructure.Persistence.Configurations;

public class StorageQuotaConfig : IEntityTypeConfiguration<StorageQuota>
{
    public void Configure(EntityTypeBuilder<StorageQuota> b)
    {
        // Một dòng số dư / người: tạo đồng thời → một lần thắng (khoá duy nhất)
        b.HasIndex(x => x.UserId).IsUnique();
    }
}

public class UploadReservationConfig : IEntityTypeConfiguration<UploadReservation>
{
    public void Configure(EntityTypeBuilder<UploadReservation> b)
    {
        // Tác vụ bảo trì quét giữ chỗ quá hạn
        b.HasIndex(x => x.ExpiresAt);
    }
}
