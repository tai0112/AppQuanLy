using LHT.Domain.Entities;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;

namespace LHT.Infrastructure.Persistence;

/// <summary>
/// Chuyến đi (Map V4). Không khoá ngoại tới giao dịch: danh sách ID nằm trong JSON (giao dịch có thể chưa đồng bộ / đã xoá) —
/// xoá chuyến đi không bao giờ xoá giao dịch, xoá giao dịch không làm hỏng chuyến đi (app bỏ qua ID không còn).
/// </summary>
public class TripConfig : IEntityTypeConfiguration<Trip>
{
    public void Configure(EntityTypeBuilder<Trip> b)
    {
        b.Property(x => x.Name).HasMaxLength(150);
        b.Property(x => x.CurrencyCode).HasMaxLength(10).HasDefaultValue("VND");
        b.Property(x => x.TxIdsJson).HasDefaultValue("[]");
        b.Property(x => x.ExcludedIdsJson).HasDefaultValue("[]");
        b.Property(x => x.RemoteIdsJson).HasDefaultValue("[]");
        b.Property(x => x.VisitsJson).HasDefaultValue("[]");
        b.Property(x => x.Revision).HasDefaultValue(0);
    }
}
