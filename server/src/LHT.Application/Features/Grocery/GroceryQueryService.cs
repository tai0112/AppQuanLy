using LHT.Application.Abstractions;
using LHT.Application.Common;
using LHT.Domain.Entities;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;
using static LHT.Application.Features.Grocery.GroceryConst;

namespace LHT.Application.Features.Grocery;

public sealed record GroceryStoreDto(Guid Id, string Code, string Name, string Region, string Channel, bool BranchVerified, string SourceKey, string SourceName, int OfferCount, DateTimeOffset? LatestAt);

public sealed record GroceryOfferDto(Guid Id, Guid StoreId, string StoreName, string SourceKey, string SourceName, string ProductKey, string ProductName, string ListingName,
    string? Brand, decimal? PackQuantity, string? PackUnit, bool IsWeighed, long PriceVnd, long? ListPriceVnd, string Availability, string PriceType, string? Conditions,
    DateTimeOffset ObservedAt, DateTimeOffset ConfirmedAt, DateTimeOffset? ValidUntil, string Origin, string? Url, bool Reference, bool IsTest);

public sealed record GroceryProductDto(string Key, string Name, string Group, string BaseUnit);
public sealed record GroceryConfigDto(IReadOnlyList<GroceryProductDto> Products, IReadOnlyList<MealTemplate> Templates, int DefaultReservePercent, double StaleHours, IReadOnlyList<string> Regions);

public sealed class SuggestItemInput
{
    public string ProductKey { get; set; } = "";
    public decimal PerPersonMeal { get; set; }
    public string? Unit { get; set; }
    public bool Optional { get; set; }
}

public sealed class SuggestRequest
{
    public long BudgetVnd { get; set; }
    public int? ReservePercent { get; set; }
    public int People { get; set; } = 2;
    public int Meals { get; set; } = 1;
    public string? TemplateKey { get; set; }
    public List<Guid>? StoreIds { get; set; }
    public string? Region { get; set; }
    public string? Channel { get; set; }
    public List<string>? Pantry { get; set; }
    public List<string>? Required { get; set; }
    public List<string>? Excluded { get; set; }
    public List<Guid>? ExcludedListings { get; set; }
    public Dictionary<string, Guid>? Locked { get; set; }
    public List<SuggestItemInput>? Items { get; set; }
}

public sealed record NeedDto(string ProductKey, string Name, decimal PerPersonMeal, decimal Amount, string Unit, bool Required, bool Optional, Guid? LockedListingId);
public sealed record StoreSuggestionDto(StoreBasket Basket, int MaxMealsAffordable);
public sealed record SuggestResponse(long BudgetVnd, int ReservePercent, long ReserveVnd, int People, int Meals, string TemplateKey, string? TemplateNote,
    IReadOnlyList<NeedDto> Needs, IReadOnlyList<string> Pantry, IReadOnlyList<StoreSuggestionDto> Stores, long? MinShortfallVnd, string Verdict, DateTimeOffset ComputedAt, bool IncludesHidden);

/// <summary>Đọc giá đã lưu và gợi ý giỏ. CHỈ đọc SQL — không bao giờ gọi website siêu thị trong request.</summary>
public sealed class GroceryQueryService(IAppDbContext db, IOptionsMonitor<GroceryOptions> options, TimeProvider clock)
{
    public const int DefaultReserve = 10;
    private GroceryOptions Opt => options.CurrentValue;

    public IReadOnlyList<MealTemplate> Templates => Opt.Templates.Count > 0 ? Opt.Templates : [MealTemplate.Default];

    public async Task<GroceryConfigDto> GetConfigAsync(CancellationToken ct)
    {
        var products = await db.Set<GroceryProduct>().AsNoTracking().OrderBy(p => p.SortOrder)
            .Select(p => new GroceryProductDto(p.Key, p.Name, p.Group, p.BaseUnit)).ToListAsync(ct);
        var regions = await VisibleStores(false).Select(s => s.Region).Distinct().OrderBy(r => r).ToListAsync(ct);
        return new GroceryConfigDto(products, Templates, DefaultReserve, await GrocerySettingsService.StaleHoursAsync(db, Opt.StaleHours, ct), regions);
    }

    private IQueryable<GroceryStore> VisibleStores(bool includeHidden)
    {
        var sources = db.Set<GrocerySource>().Where(s => includeHidden || s.DisplayEnabled).Select(s => s.Id);
        return db.Set<GroceryStore>().AsNoTracking().Where(s => s.IsActive && sources.Contains(s.SourceId));
    }

    private IQueryable<GroceryOffer> VisibleOffers(bool includeHidden)
    {
        var showTest = Opt.ShowTestData;
        var stores = VisibleStores(includeHidden).Select(s => s.Id);
        return db.Set<GroceryOffer>().AsNoTracking().Where(o => stores.Contains(o.StoreId) && (showTest || !o.IsTest));
    }

    public async Task<List<GroceryStoreDto>> GetStoresAsync(string? region, bool includeHidden, CancellationToken ct)
    {
        // Hai truy vấn gọn (cửa hàng + thống kê giá theo cửa hàng) thay vì truy vấn con lồng — EF dịch được, SQL nhẹ
        var stores = await (from s in VisibleStores(includeHidden)
                            join src in db.Set<GrocerySource>() on s.SourceId equals src.Id
                            where region == null || s.Region == region || s.Region == "VN"
                            select new { s.Id, s.Code, s.Name, s.Region, s.Channel, s.BranchVerified, SrcKey = src.Key, SrcName = src.Name }).ToListAsync(ct);
        var ids = stores.Select(s => s.Id).ToList();
        var stats = await VisibleOffers(includeHidden).Where(o => ids.Contains(o.StoreId)).GroupBy(o => o.StoreId)
            .Select(g => new { g.Key, Count = g.Count(), Latest = g.Max(o => (DateTimeOffset?)o.ConfirmedAt) }).ToDictionaryAsync(x => x.Key, ct);
        return stores.Select(s => new GroceryStoreDto(s.Id, s.Code, s.Name, s.Region, s.Channel, s.BranchVerified, s.SrcKey, s.SrcName,
                stats.TryGetValue(s.Id, out var st) ? st.Count : 0, stats.TryGetValue(s.Id, out var st2) ? st2.Latest : null))
            .OrderBy(s => s.SourceName).ThenBy(s => s.Name).ToList();
    }

    public async Task<PagedResult<GroceryOfferDto>> GetOffersAsync(Guid? storeId, string? region, string? channel, string? productKey, double? maxAgeHours, bool includeHidden,
        int page, int pageSize, CancellationToken ct)
    {
        page = Math.Max(1, page);
        pageSize = Math.Clamp(pageSize, 1, 100);
        var offset = Paging.Offset(page, pageSize);
        var now = clock.GetUtcNow();
        var q = Joined(includeHidden);
        if (storeId is { } sid) q = q.Where(x => x.Store.Id == sid);
        if (!string.IsNullOrWhiteSpace(region)) q = q.Where(x => x.Store.Region == region || x.Store.Region == "VN");
        if (!string.IsNullOrWhiteSpace(channel)) q = q.Where(x => x.Offer.Channel == channel);
        if (!string.IsNullOrWhiteSpace(productKey)) q = q.Where(x => x.Product.Key == productKey);
        if (maxAgeHours is { } h && h > 0) { var since = now.AddHours(-h); q = q.Where(x => x.Offer.ConfirmedAt >= since); }
        var total = await q.CountAsync(ct);
        var rows = await q.OrderBy(x => x.Product.SortOrder).ThenBy(x => x.Offer.PriceVnd).ThenBy(x => x.Offer.Id).Skip(offset).Take(pageSize).ToListAsync(ct);
        var stale = TimeSpan.FromHours(await GrocerySettingsService.StaleHoursAsync(db, Opt.StaleHours, ct));
        var items = rows.Select(x => new GroceryOfferDto(x.Offer.Id, x.Store.Id, x.Store.Name, x.Source.Key, x.Source.Name, x.Product.Key, x.Product.Name, x.Listing.Name,
            x.Listing.Brand, x.Listing.PackQuantity, x.Listing.PackUnit, x.Listing.IsWeighed, x.Offer.PriceVnd, x.Offer.ListPriceVnd, x.Offer.Availability, x.Offer.PriceType,
            x.Offer.Conditions, x.Offer.ObservedAt, x.Offer.ConfirmedAt, x.Offer.ValidUntil, x.Offer.Origin, x.Listing.Url,
            !x.Store.BranchVerified || x.Offer.Availability != Avail.InStock || now - x.Offer.ConfirmedAt > stale, x.Offer.IsTest)).ToList();
        return new PagedResult<GroceryOfferDto>(items, page, pageSize, total);
    }

    // Lớp với init (không phải record vị trí) để EF dịch được các điều kiện lọc theo x.Store / x.Offer sau phép chiếu
    private sealed class Row
    {
        public required GroceryOffer Offer { get; init; }
        public required GroceryListing Listing { get; init; }
        public required GroceryProduct Product { get; init; }
        public required GroceryStore Store { get; init; }
        public required GrocerySource Source { get; init; }
    }

    private IQueryable<Row> Joined(bool includeHidden) =>
        from o in VisibleOffers(includeHidden)
        join l in db.Set<GroceryListing>() on o.ListingId equals l.Id
        join p in db.Set<GroceryProduct>() on l.ProductId equals p.Id
        join s in db.Set<GroceryStore>() on o.StoreId equals s.Id
        join src in db.Set<GrocerySource>() on s.SourceId equals src.Id
        where l.MatchStatus == "auto" || l.MatchStatus == "confirmed"
        select new Row { Offer = o, Listing = l, Product = p, Store = s, Source = src };

    public async Task<SuggestResponse> SuggestAsync(SuggestRequest req, bool includeHidden, CancellationToken ct)
    {
        Validate(req);
        var now = clock.GetUtcNow();
        var products = await db.Set<GroceryProduct>().AsNoTracking().ToListAsync(ct);
        var byKey = products.ToDictionary(p => p.Key);
        var template = Templates.FirstOrDefault(t => t.Key == req.TemplateKey) ?? Templates[0];
        var items = req.Items is { Count: > 0 }
            ? req.Items.Select(i => new MealTemplateItem { ProductKey = i.ProductKey, PerPersonMeal = i.PerPersonMeal, Unit = i.Unit ?? byKey.GetValueOrDefault(i.ProductKey)?.BaseUnit ?? Units.Gram, Optional = i.Optional }).ToList()
            : template.Items;
        var pantry = new HashSet<string>((req.Pantry ?? []).Concat(req.Items is { Count: > 0 } ? [] : template.AssumedPantry));
        var excluded = new HashSet<string>(req.Excluded ?? []);
        var required = new HashSet<string>(req.Required ?? []);

        var needs = new List<NeedDto>();
        foreach (var g in items.Where(i => !excluded.Contains(i.ProductKey) && !pantry.Contains(i.ProductKey)).GroupBy(i => (i.ProductKey, i.Unit)))
        {
            var p = byKey.GetValueOrDefault(g.Key.ProductKey) ?? throw new AppException(ErrorCodes.Validation, $"Không có nguyên liệu '{g.Key.ProductKey}'");
            if (g.Key.Unit != p.BaseUnit) throw new AppException(ErrorCodes.Validation, $"{p.Name}: đơn vị phải là {BasketOptimizer.UnitLabel(p.BaseUnit)}");
            var per = g.Sum(i => i.PerPersonMeal);
            var optional = g.All(i => i.Optional) && !required.Contains(p.Key);
            Guid? locked = req.Locked is not null && req.Locked.TryGetValue(p.Key, out var lid) ? lid : null;
            needs.Add(new NeedDto(p.Key, p.Name, per, per * req.People * req.Meals, p.BaseUnit, !optional, optional, locked));
        }
        foreach (var key in required.Where(k => needs.All(n => n.ProductKey != k) && !pantry.Contains(k) && !excluded.Contains(k)))
            throw new AppException(ErrorCodes.Validation, $"Món bắt buộc '{byKey.GetValueOrDefault(key)?.Name ?? key}' cần có lượng trong mẫu");

        var rows = await Joined(includeHidden)
            .Where(x => req.StoreIds == null || req.StoreIds.Count == 0 || req.StoreIds.Contains(x.Store.Id))
            // Giá quá thời hạn của nguồn (quality.maxPriceAgeHours) không vào giỏ — lỗi tải không gia hạn giá cũ
            .Where(x => x.Source.MaxPriceAgeHours == null || x.Offer.ConfirmedAt >= now.AddHours(-(double)x.Source.MaxPriceAgeHours.Value))
            .Where(x => req.Region == null || x.Store.Region == req.Region || x.Store.Region == "VN")
            .Where(x => req.Channel == null || x.Offer.Channel == req.Channel)
            .ToListAsync(ct);
        var candidates = rows.Select(x => new OfferCandidate(x.Offer.Id, x.Listing.Id, x.Store.Id, x.Product.Key, x.Listing.Name, x.Listing.PackQuantity, x.Listing.PackUnit,
            x.Listing.IsWeighed, x.Offer.PriceVnd, x.Offer.ListPriceVnd, x.Offer.Availability, x.Offer.PriceType, x.Offer.ConfirmedAt, x.Offer.ValidUntil, x.Offer.Conditions,
            x.Listing.Url, x.Offer.Origin)).ToList();
        var storeRows = rows.Select(x => (x.Store, x.Source)).DistinctBy(x => x.Store.Id).ToList();
        if (req.StoreIds is { Count: > 0 })
        {
            // Cửa hàng đã chọn nhưng chưa có giá nào: vẫn hiện (giỏ thiếu món), không âm thầm bỏ qua
            var missing = req.StoreIds.Where(id => storeRows.All(s => s.Store.Id != id)).ToList();
            if (missing.Count > 0)
                storeRows.AddRange(await (from s in VisibleStores(includeHidden) join src in db.Set<GrocerySource>() on s.SourceId equals src.Id
                    where missing.Contains(s.Id) select new { s, src }).Select(x => ValueTuple.Create(x.s, x.src)).ToListAsync(ct));
        }
        var stores = storeRows.Select(x => new StoreInfo(x.Store.Id, x.Store.Name, x.Source.Key, x.Source.Name, x.Store.Channel, x.Store.BranchVerified, x.Store.Region)).ToList();

        var reservePct = req.ReservePercent ?? DefaultReserve;
        var stale = TimeSpan.FromHours(await GrocerySettingsService.StaleHoursAsync(db, Opt.StaleHours, ct));
        var excludedListings = new HashSet<Guid>(req.ExcludedListings ?? []);
        BasketRequest For(int meals) => new(req.BudgetVnd, reservePct,
            needs.Select(n => new NeedLine(n.ProductKey, n.Name, n.PerPersonMeal * req.People * meals, n.Unit, n.Required, n.LockedListingId)).ToList(), now, stale, excludedListings);

        var result = BasketOptimizer.Suggest(For(req.Meals), stores, candidates);
        var byStore = candidates.GroupBy(c => c.StoreId).ToDictionary(g => g.Key, g => (IReadOnlyList<OfferCandidate>)g.ToList());
        // Ảnh thật đã duyệt (nguồn bật hiện ảnh + hiện giá): gắn vào đúng mặt hàng; không có → app dùng hình minh họa
        var listingIds = result.Stores.SelectMany(b => b.Lines).SelectMany(l => l.Picks.Concat(l.Alternatives)).Select(p => p.ListingId).ToHashSet();
        var images = await GroceryImageService.UrlsAsync(db, listingIds, ct);
        PackPick Img(PackPick p) => images.TryGetValue(p.ListingId, out var u) ? p with { ImageUrl = u } : p;
        var baskets = images.Count == 0 ? result.Stores
            : result.Stores.Select(b => b with { Lines = [.. b.Lines.Select(l => l with { Picks = [.. l.Picks.Select(Img)], Alternatives = [.. l.Alternatives.Select(Img)] })] }).ToList();
        var list = baskets.Select(b => new StoreSuggestionDto(b,
            b.Complete ? BasketOptimizer.MaxMealsAffordable(For, b.Store, byStore.GetValueOrDefault(b.Store.StoreId) ?? []) : 0)).ToList();
        return new SuggestResponse(req.BudgetVnd, reservePct, result.ReserveVnd, req.People, req.Meals, template.Key, req.Items is { Count: > 0 } ? null : template.Note,
            needs, [.. pantry.Order()], list, result.MinShortfallVnd, result.Verdict, now, includeHidden);
    }

    private static void Validate(SuggestRequest r)
    {
        if (r.BudgetVnd is < 1_000 or > 100_000_000) throw new AppException(ErrorCodes.Validation, "Ngân sách từ 1.000đ đến 100 triệu");
        if (r.ReservePercent is < 0 or > 50) throw new AppException(ErrorCodes.Validation, "Dự phòng từ 0 đến 50%");
        if (r.People is < 1 or > 20) throw new AppException(ErrorCodes.Validation, "Số người từ 1 đến 20");
        if (r.Meals is < 1 or > 42) throw new AppException(ErrorCodes.Validation, "Số bữa từ 1 đến 42");
        if (r.Items is { Count: > 30 }) throw new AppException(ErrorCodes.Validation, "Tối đa 30 món");
        if (r.StoreIds is { Count: > 20 }) throw new AppException(ErrorCodes.Validation, "Tối đa 20 cửa hàng");
        if (r.Channel is not (null or "online" or "instore")) throw new AppException(ErrorCodes.Validation, "Kênh không hợp lệ");
        foreach (var i in r.Items ?? [])
        {
            if (i.PerPersonMeal is <= 0 or > 10_000) throw new AppException(ErrorCodes.Validation, "Lượng mỗi người mỗi bữa không hợp lệ");
            if (i.Unit is not null && !Units.All.Contains(i.Unit)) throw new AppException(ErrorCodes.Validation, "Đơn vị không hợp lệ");
        }
    }
}
