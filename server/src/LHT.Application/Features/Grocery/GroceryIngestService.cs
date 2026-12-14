using LHT.Application.Abstractions;
using LHT.Domain.Entities;
using Microsoft.EntityFrameworkCore;
using static LHT.Application.Features.Grocery.GroceryConst;

namespace LHT.Application.Features.Grocery;

public sealed record IngestOutcome(string Action, Guid? OfferId, string? IssueCode, Guid? ListingId = null); // created | changed | confirmed | pending | not_modified | skipped | catalog

/// <summary>
/// Ghi một sản phẩm đọc được vào SQL. Giá hiện hành (GroceryOffer) tách khỏi lịch sử (GroceryPriceHistory):
///  • chưa có → tạo + 1 dòng lịch sử;
///  • không đổi → chỉ cập nhật "xác nhận lúc" (không sinh điểm giá giả);
///  • đổi trong ngưỡng → cập nhật + 1 dòng lịch sử (khoá OfferId + RunKey: chạy lại cùng lượt không ghi trùng);
///  • lệch quá ngưỡng → giữ giá đã xác minh, đưa giá mới vào chờ duyệt.
/// Lỗi tải / lỗi parser không đụng tới giá hiện hành.
/// </summary>
public sealed class GroceryIngestService(IAppDbContext db, TimeProvider clock)
{
    public double MaxChangePercent { get; set; } = 50;

    /// <summary>true (máy chủ / worker): đọc ngưỡng lệch giá từ cài đặt SQL một lần mỗi phạm vi (mỗi lượt) — đổi trên app có hiệu lực từ lượt sau.</summary>
    public bool UseDbSettings { get; set; }

    private bool _settingsLoaded;

    public async Task<IngestOutcome> ApplyAsync(GrocerySource source, GroceryStore store, PageResult page, string runKey, bool isTest, string origin, CancellationToken ct,
        bool catalogOnly = false)
    {
        var now = clock.GetUtcNow();
        if (page.Status == "not_modified")
        {
            // 304: chỉ xác nhận lại đúng phạm vi đã lưu của URL này
            var ids = await db.Set<GroceryListing>().Where(l => l.SourceId == source.Id && l.Url == page.Url).Select(l => l.Id).ToListAsync(ct);
            if (ids.Count == 0) return new IngestOutcome("skipped", null, null);
            await db.Set<GroceryOffer>().Where(o => ids.Contains(o.ListingId) && o.StoreId == store.Id && o.PendingPriceVnd == null)
                .ExecuteUpdateAsync(s => s.SetProperty(o => o.ConfirmedAt, now).SetProperty(o => o.UpdatedAt, now), ct);
            return new IngestOutcome("not_modified", null, null);
        }
        if (page.Listings.Count == 0) return new IngestOutcome("skipped", null, null);
        IngestOutcome last = new("skipped", null, null);
        foreach (var item in page.Listings)
        {
            last = await ApplyListingAsync(source, store, item, item.DetailUrl ?? (string.IsNullOrEmpty(page.Url) ? null : page.Url), page.At, page.Etag, page.LastModified,
                runKey, isTest, origin, now, ct, catalogOnly);
            Count(last.Action);
        }
        return last;
    }

    public int Created, Changed, Confirmed, Pending, CatalogOnly;
    private void Count(string a)
    {
        switch (a) { case "created": Created++; break; case "changed": Changed++; break; case "confirmed": Confirmed++; break; case "pending": Pending++; break; case "catalog": CatalogOnly++; break; }
    }

    public async Task<IngestOutcome> ApplyListingAsync(GrocerySource source, GroceryStore store, ParsedListing p, string? url, DateTimeOffset at, string? etag, string? lastModified,
        string runKey, bool isTest, string origin, DateTimeOffset now, CancellationToken ct, bool catalogOnly = false)
    {
        if (UseDbSettings && !_settingsLoaded)
        {
            MaxChangePercent = await GrocerySettingsService.MaxChangePercentAsync(db, MaxChangePercent, ct);
            _settingsLoaded = true;
        }
        var listing = await db.Set<GroceryListing>().FirstOrDefaultAsync(l => l.SourceId == source.Id && l.SourceSku == p.Sku && l.Variant == p.Variant, ct);
        var products = await db.Set<GroceryProduct>().AsNoTracking().ToListAsync(ct);
        if (listing is null)
        {
            listing = new GroceryListing { Id = Guid.CreateVersion7(), SourceId = source.Id, SourceSku = p.Sku, Variant = p.Variant, IsTest = isTest };
            db.Set<GroceryListing>().Add(listing);
        }
        listing.Name = Trunc(p.Name, 300)!;
        listing.Brand = Trunc(p.Brand, 120);
        listing.Gtin = Trunc(p.Gtin, 20);
        // Trang danh sách (nhiều mặt hàng) không dùng ETag cho từng mặt hàng
        if (url is not null) listing.Url = Trunc(url, 500);
        listing.Etag = Trunc(etag, 120);
        listing.LastModifiedHeader = Trunc(lastModified, 60);
        listing.IsWeighed = p.Pack.IsWeighed;
        listing.PackCount = p.Pack.PackCount;
        // URL ảnh của CHÍNH mặt hàng này — chỉ ghi khi nguồn cho phép tải ảnh (tắt → không lưu gì về ảnh)
        if (source.ImagesCollect && p.ImageUrl is { Length: > 0 and <= 1000 } img) listing.ImageSourceUrl = img;
        // Ghép nguyên liệu: giữ quyết định của quản trị (confirmed / rejected), còn lại ghép lại theo từ khoá
        if (listing.MatchStatus is not ("confirmed" or "rejected"))
        {
            var key = GroceryCatalog.AutoMatch(p.Name, products.Select(x => (x.Key, x.Keywords, x.ExcludeKeywords)));
            var prod = key is null ? null : products.First(x => x.Key == key);
            listing.ProductId = prod?.Id;
            listing.MatchStatus = prod is null ? "none" : "auto";
        }
        var baseUnit = listing.ProductId is { } pid ? products.FirstOrDefault(x => x.Id == pid)?.BaseUnit : null;
        var (qty, unit) = p.Pack.For(baseUnit);
        listing.PackQuantity = qty; // lượng tịnh của MỘT đơn vị bán (đã nhân số gói)
        listing.PackUnit = unit;

        // Chỉ lưu danh mục: thiếu giá / "Liên hệ" / giá 0 / chế độ chỉ danh mục → KHÔNG tạo giá, KHÔNG làm mới thời điểm xác minh của giá cũ
        if (catalogOnly || !p.HasPrice)
        {
            await db.SaveChangesAsync(ct);
            return new IngestOutcome("catalog", null, p.PriceIssue, listing.Id);
        }

        // Tách loại giá: có điều kiện (mua kèm / số lượng / hội viên…) → không phải giá mua lẻ; có hạn → khuyến mại có thời hạn; còn lại → giá thường
        var priceType = p.Conditions is { Length: > 0 } ? PriceTypes.Condition : p.ValidUntil is not null ? PriceTypes.Promo : PriceTypes.Regular;
        var offer = await db.Set<GroceryOffer>().FirstOrDefaultAsync(o => o.ListingId == listing.Id && o.StoreId == store.Id && o.Channel == store.Channel && o.PriceType == priceType, ct);
        var conditions = p.Conditions is { Length: > 0 } c0 ? Trunc(c0, 300)
            : p.ListPriceVnd is { } lp && lp > p.PriceVnd ? (p.ValidUntil is null ? "Giá bán web thấp hơn giá niêm yết, không rõ hạn ưu đãi" : "Khuyến mại có thời hạn") : null;
        if (offer is null)
        {
            offer = new GroceryOffer
            {
                Id = Guid.CreateVersion7(), ListingId = listing.Id, StoreId = store.Id, Channel = store.Channel, PriceType = priceType, ValidUntil = p.ValidUntil,
                PriceVnd = p.PriceVnd, ListPriceVnd = p.ListPriceVnd, Availability = p.Availability, Conditions = conditions,
                ObservedAt = at, ConfirmedAt = at, Origin = origin, EvidenceUrl = Trunc(url, 500), IsTest = isTest,
            };
            db.Set<GroceryOffer>().Add(offer);
            AddHistory(offer, runKey);
            await db.SaveChangesAsync(ct);
            return new IngestOutcome("created", offer.Id, null, listing.Id);
        }

        var changed = offer.PriceVnd != p.PriceVnd || offer.ListPriceVnd != p.ListPriceVnd || offer.Availability != p.Availability || offer.Conditions != conditions
            || offer.ValidUntil != p.ValidUntil;
        if (!changed)
        {
            offer.ConfirmedAt = at;
            offer.PendingPriceVnd = null; offer.PendingReason = null; offer.PendingAt = null;
            await db.SaveChangesAsync(ct);
            return new IngestOutcome("confirmed", offer.Id, null, listing.Id);
        }

        if (IsAnomaly(offer.PriceVnd, p.PriceVnd, MaxChangePercent))
        {
            offer.PendingPriceVnd = p.PriceVnd;
            offer.PendingReason = $"Lệch {Pct(offer.PriceVnd, p.PriceVnd):0}% so với giá đã xác minh";
            offer.PendingAt = at;
            db.Set<GroceryIssue>().Add(new GroceryIssue
            {
                Id = Guid.CreateVersion7(), SourceId = source.Id, Url = Trunc(url, 500), Code = Err.PriceAnomaly,
                Detail = $"{offer.PriceVnd} → {p.PriceVnd}", OccurredAt = now,
            });
            await db.SaveChangesAsync(ct);
            return new IngestOutcome("pending", offer.Id, Err.PriceAnomaly, listing.Id);
        }

        offer.PriceVnd = p.PriceVnd;
        offer.ListPriceVnd = p.ListPriceVnd;
        offer.Availability = p.Availability;
        offer.Conditions = conditions;
        offer.ValidUntil = p.ValidUntil;
        offer.ObservedAt = at;
        offer.ConfirmedAt = at;
        offer.Origin = origin;
        offer.PendingPriceVnd = null; offer.PendingReason = null; offer.PendingAt = null;
        if (!await db.Set<GroceryPriceHistory>().AnyAsync(h => h.OfferId == offer.Id && h.RunKey == runKey, ct)) AddHistory(offer, runKey);
        await db.SaveChangesAsync(ct);
        return new IngestOutcome("changed", offer.Id, null, listing.Id);
    }

    private void AddHistory(GroceryOffer o, string runKey) => db.Set<GroceryPriceHistory>().Add(new GroceryPriceHistory
    {
        Id = Guid.CreateVersion7(), OfferId = o.Id, PriceVnd = o.PriceVnd, ListPriceVnd = o.ListPriceVnd, Availability = o.Availability,
        Conditions = o.Conditions, ObservedAt = o.ObservedAt, RunKey = runKey,
    });

    public static bool IsAnomaly(long oldPrice, long newPrice, double maxPct) => oldPrice > 0 && Pct(oldPrice, newPrice) > maxPct;
    private static double Pct(long a, long b) => Math.Abs(b - a) * 100.0 / a;
    private static string? Trunc(string? s, int n) => s is null ? null : s.Length <= n ? s : s[..n];
}

/// <summary>
/// Ghi kết quả lượt vào SQL: mỗi trang một transaction ngắn — kiểm chủ giữ việc (UPDATE lease có điều kiện) → ghi giá → checkpoint → commit.
/// Mất quyền giữ việc → rollback, dừng. Lỗi trang → GroceryIssue (đã làm sạch), không đụng giá hiện hành.
/// </summary>
public sealed class SqlRunSink(IAppDbContext db, GroceryJobQueue queue, GroceryIngestService ingest, GrocerySource source, GroceryStore store,
    Guid jobId, string owner, string runKey, bool isTest, string parserVersion, int urlCount, int? configVersion) : IGroceryRunSink
{
    private Dictionary<string, (string?, string?)>? _validators;
    public int NotModified;
    public int Created => ingest.Created;
    public int Changed => ingest.Changed;
    public int Confirmed => ingest.Confirmed;
    public int Pending => ingest.Pending;

    /// <summary>Lý do dừng khi OnPageAsync trả false: LEASE_LOST, SOURCE_DISABLED, CONFIG_CHANGED.</summary>
    public string? StopReason { get; private set; }

    public (string? Etag, string? LastModified) Validators(Uri url)
    {
        _validators ??= db.Set<GroceryListing>().AsNoTracking().Where(l => l.SourceId == source.Id && l.Url != null && (l.Etag != null || l.LastModifiedHeader != null))
            .Select(l => new { l.Url, l.Etag, l.LastModifiedHeader }).ToList()
            .GroupBy(x => x.Url!).ToDictionary(g => g.Key, g => (g.First().Etag, g.First().LastModifiedHeader));
        return _validators.GetValueOrDefault(url.ToString());
    }

    public async Task<bool> OnPageAsync(PageResult page, int nextCheckpoint, RunCounters counters, CancellationToken ct)
    {
        var strategy = db.Database.CreateExecutionStrategy();
        return await strategy.ExecuteAsync(async () =>
        {
            db.ChangeTracker.Clear();
            await using var tx = await db.Database.BeginTransactionAsync(ct);
            if (!await queue.RenewAsync(jobId, owner, counters.ToProgress(nextCheckpoint, urlCount, parserVersion), ct))
            {
                await tx.RollbackAsync(ct);
                StopReason = Err.LeaseLost;
                return false;
            }
            // Kiểm tra lại ngay trước khi ghi: nguồn bị tắt / đổi phiên bản cấu hình → job cũ không được phát hành giá
            var cur = await db.Set<GrocerySource>().AsNoTracking().Where(x => x.Id == source.Id)
                .Select(x => new { x.CollectEnabled, x.ActiveConfigVersion }).FirstOrDefaultAsync(ct);
            if (cur is null || !cur.CollectEnabled || cur.ActiveConfigVersion != configVersion)
            {
                await tx.RollbackAsync(ct);
                StopReason = cur is { CollectEnabled: true } ? Err.ConfigChanged : Err.SourceDisabled;
                return false;
            }
            if (page.Status == "error")
            {
                db.Set<GroceryIssue>().Add(new GroceryIssue
                {
                    Id = Guid.CreateVersion7(), JobId = jobId, SourceId = source.Id, Url = page.Url.Length > 500 ? page.Url[..500] : page.Url,
                    Code = page.ErrorCode ?? "UNKNOWN", Detail = page.Detail is { Length: > 500 } d ? d[..500] : page.Detail, OccurredAt = page.At,
                });
                await db.SaveChangesAsync(ct);
            }
            else
            {
                var r = await ingest.ApplyAsync(source, store, page, runKey, isTest, "crawl", ct);
                if (r.Action == "not_modified") NotModified++;
            }
            await tx.CommitAsync(ct);
            return true;
        });
    }
}
