using LHT.Domain.Entities;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;

namespace LHT.Infrastructure.Persistence;

// Đi chợ: dữ liệu giá dùng chung (không có NguoiDungId) + kế hoạch theo người dùng.
// Khoá nghiệp vụ duy nhất (lọc bản ghi chưa xoá mềm) để worker / nhập CSV chạy lại không sinh trùng.

public class GrocerySourceConfig : IEntityTypeConfiguration<GrocerySource>
{
    public void Configure(EntityTypeBuilder<GrocerySource> b)
    {
        b.Property(x => x.Key).HasMaxLength(30).IsRequired();
        b.Property(x => x.Name).HasMaxLength(120).IsRequired();
        b.Property(x => x.HomeUrl).HasMaxLength(300);
        b.Property(x => x.AllowedHosts).HasMaxLength(300);
        b.Property(x => x.TermsUrl).HasMaxLength(300);
        b.Property(x => x.CollectStatus).HasMaxLength(20).IsRequired();
        b.Property(x => x.DisplayStatus).HasMaxLength(20).IsRequired();
        b.Property(x => x.EvidenceNote).HasMaxLength(2000);
        b.Property(x => x.ScheduleTime).HasMaxLength(5).IsRequired();
        b.Property(x => x.PauseReason).HasMaxLength(200);
        b.Property(x => x.LastErrorCode).HasMaxLength(40);
        b.Property(x => x.ParserVersion).HasMaxLength(30);
        b.Property(x => x.AdapterKey).HasMaxLength(30).IsRequired();
        b.HasIndex(x => x.Key).IsUnique().HasFilter(Cfg.NotDeleted);
    }
}

public class GrocerySourceVersionConfig : IEntityTypeConfiguration<GrocerySourceVersion>
{
    public void Configure(EntityTypeBuilder<GrocerySourceVersion> b)
    {
        b.Property(x => x.AdapterKey).HasMaxLength(30).IsRequired();
        b.Property(x => x.ConfigJson).IsRequired(); // tên kết thúc bằng Json → nvarchar(max)
        b.Property(x => x.ConfigHash).HasMaxLength(64).IsRequired();
        b.Property(x => x.Status).HasMaxLength(10).IsRequired();
        b.Property(x => x.TestSummary).HasMaxLength(500);
        b.Property(x => x.ChangeNote).HasMaxLength(300);
        b.HasOne<GrocerySource>().WithMany().HasForeignKey(x => x.SourceId);
        b.HasIndex(x => new { x.SourceId, x.Version }).IsUnique();
    }
}

public class GroceryStoreConfig : IEntityTypeConfiguration<GroceryStore>
{
    public void Configure(EntityTypeBuilder<GroceryStore> b)
    {
        b.Property(x => x.Code).HasMaxLength(60).IsRequired();
        b.Property(x => x.Name).HasMaxLength(200).IsRequired();
        b.Property(x => x.Region).HasMaxLength(20).IsRequired();
        b.Property(x => x.Channel).HasMaxLength(10).IsRequired();
        b.Property(x => x.ExternalCode).HasMaxLength(60);
        b.Property(x => x.Address).HasMaxLength(300);
        b.HasOne<GrocerySource>().WithMany().HasForeignKey(x => x.SourceId);
        b.HasIndex(x => new { x.SourceId, x.Code }).IsUnique().HasFilter(Cfg.NotDeleted);
        b.HasIndex(x => new { x.Region, x.IsActive });
    }
}

public class GroceryProductConfig : IEntityTypeConfiguration<GroceryProduct>
{
    public void Configure(EntityTypeBuilder<GroceryProduct> b)
    {
        b.Property(x => x.Key).HasMaxLength(40).IsRequired();
        b.Property(x => x.Name).HasMaxLength(120).IsRequired();
        b.Property(x => x.Group).HasMaxLength(20).IsRequired();
        b.Property(x => x.BaseUnit).HasMaxLength(10).IsRequired();
        b.Property(x => x.Keywords).HasMaxLength(1000);
        b.Property(x => x.ExcludeKeywords).HasMaxLength(1000);
        b.HasIndex(x => x.Key).IsUnique().HasFilter(Cfg.NotDeleted);
    }
}

public class GroceryListingConfig : IEntityTypeConfiguration<GroceryListing>
{
    public void Configure(EntityTypeBuilder<GroceryListing> b)
    {
        b.Property(x => x.SourceSku).HasMaxLength(60).IsRequired();
        b.Property(x => x.Variant).HasMaxLength(30).IsRequired();
        b.Property(x => x.Name).HasMaxLength(300).IsRequired();
        b.Property(x => x.Brand).HasMaxLength(120);
        b.Property(x => x.Gtin).HasMaxLength(20);
        b.Property(x => x.PackQuantity).HasPrecision(19, 4);
        b.Property(x => x.PackUnit).HasMaxLength(10);
        b.Property(x => x.Url).HasMaxLength(500);
        b.Property(x => x.MatchStatus).HasMaxLength(12).IsRequired();
        b.Property(x => x.Etag).HasMaxLength(120);
        b.Property(x => x.LastModifiedHeader).HasMaxLength(60);
        b.Property(x => x.ImageSourceUrl).HasMaxLength(1000);
        b.HasOne<GrocerySource>().WithMany().HasForeignKey(x => x.SourceId);
        b.HasOne<GroceryProduct>().WithMany().HasForeignKey(x => x.ProductId);
        b.HasIndex(x => new { x.SourceId, x.SourceSku, x.Variant }).IsUnique().HasFilter(Cfg.NotDeleted);
        b.HasIndex(x => new { x.ProductId, x.MatchStatus });
    }
}

public class GroceryOfferConfig : IEntityTypeConfiguration<GroceryOffer>
{
    public void Configure(EntityTypeBuilder<GroceryOffer> b)
    {
        b.Property(x => x.Channel).HasMaxLength(10).IsRequired();
        b.Property(x => x.PriceType).HasMaxLength(10).IsRequired();
        b.Property(x => x.Availability).HasMaxLength(14).IsRequired();
        b.Property(x => x.Conditions).HasMaxLength(300);
        b.Property(x => x.Origin).HasMaxLength(10).IsRequired();
        b.Property(x => x.EvidenceUrl).HasMaxLength(500);
        b.Property(x => x.PendingReason).HasMaxLength(200);
        b.HasOne<GroceryListing>().WithMany().HasForeignKey(x => x.ListingId);
        b.HasOne<GroceryStore>().WithMany().HasForeignKey(x => x.StoreId);
        b.HasIndex(x => new { x.ListingId, x.StoreId, x.Channel, x.PriceType }).IsUnique().HasFilter(Cfg.NotDeleted);
        b.HasIndex(x => new { x.StoreId, x.ConfirmedAt });
    }
}

public class GroceryPriceHistoryConfig : IEntityTypeConfiguration<GroceryPriceHistory>
{
    public void Configure(EntityTypeBuilder<GroceryPriceHistory> b)
    {
        b.Property(x => x.Availability).HasMaxLength(14).IsRequired();
        b.Property(x => x.Conditions).HasMaxLength(300);
        b.Property(x => x.RunKey).HasMaxLength(80).IsRequired();
        b.HasOne<GroceryOffer>().WithMany().HasForeignKey(x => x.OfferId);
        b.HasIndex(x => new { x.OfferId, x.RunKey }).IsUnique();
        b.HasIndex(x => new { x.OfferId, x.ObservedAt }).IsDescending(false, true);
    }
}

public class GroceryJobConfig : IEntityTypeConfiguration<GroceryJob>
{
    public void Configure(EntityTypeBuilder<GroceryJob> b)
    {
        b.Property(x => x.ScopeKey).HasMaxLength(60).IsRequired();
        b.Property(x => x.RunKey).HasMaxLength(80).IsRequired();
        b.Property(x => x.Trigger).HasMaxLength(10).IsRequired();
        b.Property(x => x.Status).HasMaxLength(12).IsRequired();
        b.Property(x => x.LeaseOwner).HasMaxLength(80);
        b.Property(x => x.ErrorCode).HasMaxLength(40);
        b.Property(x => x.ParserVersion).HasMaxLength(30);
        b.Property(x => x.Kind).HasMaxLength(10).IsRequired();
        b.HasOne<GrocerySource>().WithMany().HasForeignKey(x => x.SourceId);
        b.HasIndex(x => new { x.SourceId, x.ScopeKey, x.RunKey }).IsUnique().HasFilter(Cfg.NotDeleted);
        b.HasIndex(x => new { x.Status, x.LeaseUntil });
    }
}

public class GroceryIssueConfig : IEntityTypeConfiguration<GroceryIssue>
{
    public void Configure(EntityTypeBuilder<GroceryIssue> b)
    {
        b.Property(x => x.Url).HasMaxLength(500);
        b.Property(x => x.Code).HasMaxLength(40).IsRequired();
        b.Property(x => x.Detail).HasMaxLength(500);
        b.HasIndex(x => new { x.SourceId, x.OccurredAt }).IsDescending(false, true);
        b.HasIndex(x => x.JobId);
    }
}

public class GroceryWorkerConfig : IEntityTypeConfiguration<GroceryWorker>
{
    public void Configure(EntityTypeBuilder<GroceryWorker> b)
    {
        b.Property(x => x.InstanceId).HasMaxLength(80).IsRequired();
        b.Property(x => x.HostName).HasMaxLength(120).IsRequired();
        b.Property(x => x.Version).HasMaxLength(60);
        b.Property(x => x.Os).HasMaxLength(60);
        b.Property(x => x.Mode).HasMaxLength(10).IsRequired();
        b.HasIndex(x => x.InstanceId).IsUnique().HasFilter(Cfg.NotDeleted);
    }
}

public class ShoppingPlanConfig : IEntityTypeConfiguration<ShoppingPlan>
{
    public void Configure(EntityTypeBuilder<ShoppingPlan> b)
    {
        b.Property(x => x.Name).HasMaxLength(120).IsRequired();
        b.Property(x => x.Status).HasMaxLength(10).IsRequired();
        b.Property(x => x.Revision).IsConcurrencyToken();
    }
}

public class ShoppingItemConfig : IEntityTypeConfiguration<ShoppingItem>
{
    public void Configure(EntityTypeBuilder<ShoppingItem> b)
    {
        b.Property(x => x.ProductKey).HasMaxLength(40).IsRequired();
        b.Property(x => x.Name).HasMaxLength(300).IsRequired();
        b.Property(x => x.PackLabel).HasMaxLength(120);
        b.HasOne<ShoppingPlan>().WithMany().HasForeignKey(x => x.PlanId);
        b.HasIndex(x => new { x.PlanId, x.SortOrder });
    }
}

public class GroceryHostPolicyConfig : IEntityTypeConfiguration<GroceryHostPolicy>
{
    public void Configure(EntityTypeBuilder<GroceryHostPolicy> b)
    {
        b.Property(x => x.Host).HasMaxLength(253).IsRequired();
        b.Property(x => x.Status).HasMaxLength(10).IsRequired();
        b.Property(x => x.PathPrefixes).HasMaxLength(500);
        b.Property(x => x.TermsUrl).HasMaxLength(300);
        b.Property(x => x.Basis).HasMaxLength(1000);
        b.Property(x => x.ReviewNote).HasMaxLength(300);
        b.Property(x => x.CreatedFrom).HasMaxLength(12).IsRequired();
        b.Property(x => x.UsageDay).HasMaxLength(10);
        b.HasIndex(x => x.Host).IsUnique().HasFilter(Cfg.NotDeleted);
    }
}

public class GroceryCrawlTargetConfig : IEntityTypeConfiguration<GroceryCrawlTarget>
{
    public void Configure(EntityTypeBuilder<GroceryCrawlTarget> b)
    {
        b.Property(x => x.ScopeKey).HasMaxLength(60).IsRequired();
        b.Property(x => x.TargetKind).HasMaxLength(10).IsRequired();
        b.Property(x => x.Url).HasMaxLength(1000).IsRequired();
        b.Property(x => x.UrlHash).HasMaxLength(64).IsRequired();
        b.Property(x => x.Sku).HasMaxLength(60);
        b.Property(x => x.Status).HasMaxLength(12).IsRequired();
        b.Property(x => x.LastErrorCode).HasMaxLength(40);
        b.Property(x => x.Etag).HasMaxLength(120);
        b.Property(x => x.LastModifiedHeader).HasMaxLength(60);
        b.HasOne<GrocerySource>().WithMany().HasForeignKey(x => x.SourceId);
        b.HasIndex(x => new { x.SourceId, x.ScopeKey, x.ConfigVersion, x.UrlHash }).IsUnique().HasFilter(Cfg.NotDeleted);
        b.HasIndex(x => new { x.SourceId, x.ScopeKey, x.ConfigVersion, x.Status, x.NextDueAt });
    }
}

public class GroceryRunItemConfig : IEntityTypeConfiguration<GroceryRunItem>
{
    public void Configure(EntityTypeBuilder<GroceryRunItem> b)
    {
        b.Property(x => x.Url).HasMaxLength(1000).IsRequired();
        b.Property(x => x.Status).HasMaxLength(10).IsRequired();
        b.Property(x => x.ErrorCode).HasMaxLength(40);
        b.HasOne<GroceryJob>().WithMany().HasForeignKey(x => x.JobId);
        b.HasIndex(x => new { x.JobId, x.Position }).IsUnique();
        b.HasIndex(x => x.CreatedAt);
    }
}

public class GroceryAuditEventConfig : IEntityTypeConfiguration<GroceryAuditEvent>
{
    public void Configure(EntityTypeBuilder<GroceryAuditEvent> b)
    {
        b.Property(x => x.Action).HasMaxLength(40).IsRequired();
        b.Property(x => x.Reason).HasMaxLength(300);
        b.HasIndex(x => new { x.SourceId, x.OccurredAt }).IsDescending(false, true);
        b.HasIndex(x => x.OccurredAt);
    }
}

public class GroceryImageConfig : IEntityTypeConfiguration<GroceryImage>
{
    public void Configure(EntityTypeBuilder<GroceryImage> b)
    {
        b.Property(x => x.Origin).HasMaxLength(10).IsRequired();
        b.Property(x => x.SourceUrl).HasMaxLength(1000);
        b.Property(x => x.Status).HasMaxLength(12).IsRequired();
        b.Property(x => x.Hash).HasMaxLength(64);
        b.Property(x => x.ErrorCode).HasMaxLength(40);
        b.HasOne<GroceryListing>().WithMany().HasForeignKey(x => x.ListingId);
        b.HasIndex(x => x.ListingId).IsUnique().HasFilter(Cfg.NotDeleted); // một mặt hàng nguồn = một ảnh
        b.HasIndex(x => new { x.SourceId, x.Status });
        b.HasIndex(x => x.Hash);
    }
}

public class GroceryImageBlobConfig : IEntityTypeConfiguration<GroceryImageBlob>
{
    public void Configure(EntityTypeBuilder<GroceryImageBlob> b)
    {
        b.Property(x => x.Hash).HasMaxLength(64).IsRequired();
        b.Property(x => x.ContentType).HasMaxLength(30).IsRequired();
        b.Property(x => x.Bytes).IsRequired();
        b.HasIndex(x => x.Hash).IsUnique().HasFilter(Cfg.NotDeleted);
    }
}
