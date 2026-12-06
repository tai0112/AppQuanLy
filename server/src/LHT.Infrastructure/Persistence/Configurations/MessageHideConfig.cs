using LHT.Domain.Entities;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;

namespace LHT.Infrastructure.Persistence;

public class MessageHideConfig : IEntityTypeConfiguration<MessageHide>
{
    public void Configure(EntityTypeBuilder<MessageHide> b)
    {
        b.HasOne<Message>().WithMany().HasForeignKey(x => x.MessageId);
        b.HasOne<User>().WithMany().HasForeignKey(x => x.UserId);
        b.HasIndex(x => new { x.UserId, x.MessageId }).IsUnique().HasFilter(Cfg.NotDeleted);
    }
}
