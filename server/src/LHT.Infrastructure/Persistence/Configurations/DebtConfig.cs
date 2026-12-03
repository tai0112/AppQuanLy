using LHT.Domain.Entities;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;

namespace LHT.Infrastructure.Persistence;

public class DebtConfig : IEntityTypeConfiguration<Debt>
{
    public void Configure(EntityTypeBuilder<Debt> b)
    {
        b.Property(x => x.Person).HasMaxLength(200);
        b.Property(x => x.CurrencyCode).HasMaxLength(10);
        b.HasIndex(x => new { x.UserId, x.DueDate });
        b.HasIndex(x => x.AccountId);
    }
}

