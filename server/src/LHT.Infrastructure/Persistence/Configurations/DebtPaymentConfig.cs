using LHT.Domain.Entities;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;

namespace LHT.Infrastructure.Persistence;

public class DebtPaymentConfig : IEntityTypeConfiguration<DebtPayment>
{
    public void Configure(EntityTypeBuilder<DebtPayment> b)
    {
        b.HasIndex(x => new { x.DebtId, x.OccurredAt });
        b.HasIndex(x => x.AccountId);
    }
}

