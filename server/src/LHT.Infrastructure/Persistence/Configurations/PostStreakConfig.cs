using LHT.Domain.Entities;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;

namespace LHT.Infrastructure.Persistence.Configurations;

public class PostStreakConfig : IEntityTypeConfiguration<PostStreak>
{
    public void Configure(EntityTypeBuilder<PostStreak> b)
    {
        b.HasIndex(x => x.UserId).IsUnique(); // một dòng tóm tắt / người
        b.HasIndex(x => x.CurrentDays); // quản trị sắp theo chuỗi
    }
}

public class PostStreakRecoveryConfig : IEntityTypeConfiguration<PostStreakRecovery>
{
    public void Configure(EntityTypeBuilder<PostStreakRecovery> b)
    {
        // Một ngày bỏ lỡ chỉ khôi phục một lần (hai máy bấm cùng lúc → một lượt); gửi lại cùng mã yêu cầu → không thêm dòng
        b.HasIndex(x => new { x.UserId, x.MissedDay }).IsUnique();
        b.HasIndex(x => new { x.UserId, x.RequestId }).IsUnique();
        b.HasIndex(x => new { x.UserId, x.MonthKey });
    }
}

public class PostStreakAuditConfig : IEntityTypeConfiguration<PostStreakAudit>
{
    public void Configure(EntityTypeBuilder<PostStreakAudit> b)
    {
        b.Property(x => x.Action).HasMaxLength(40);
        b.Property(x => x.Reason).HasMaxLength(500);
        b.HasIndex(x => new { x.UserId, x.CreatedAt });
    }
}

public class PostStreakBackfillRunConfig : IEntityTypeConfiguration<PostStreakBackfillRun>
{
    public void Configure(EntityTypeBuilder<PostStreakBackfillRun> b) { }
}
