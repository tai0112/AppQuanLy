namespace LHT.Application.Features.Grocery;

/// <summary>Một nhu cầu đã tổng hợp theo nguyên liệu (trước khi làm tròn gói).</summary>
public sealed record NeedLine(string ProductKey, string Name, decimal Amount, string Unit, bool Required, Guid? LockedListingId = null);

/// <summary>Một giá hiện hành có thể chọn (đã lọc nguồn được hiển thị).</summary>
public sealed record OfferCandidate(
    Guid OfferId,
    Guid ListingId,
    Guid StoreId,
    string ProductKey,
    string ListingName,
    decimal? PackQuantity,
    string? PackUnit,
    bool IsWeighed,
    long PriceVnd,
    long? ListPriceVnd,
    string Availability,
    string PriceType,
    DateTimeOffset ConfirmedAt,
    DateTimeOffset? ValidUntil,
    string? Conditions,
    string? Url,
    string Origin);

public sealed record StoreInfo(Guid StoreId, string StoreName, string SourceKey, string SourceName, string Channel, bool BranchVerified, string Region);

public sealed record BasketRequest(long BudgetVnd, int ReservePercent, IReadOnlyList<NeedLine> Needs, DateTimeOffset Now, TimeSpan StaleAfter, ISet<Guid>? ExcludedListings = null);

/// <param name="ImageUrl">Ảnh thật đã duyệt (đường dẫn tương đối của API) — tuỳ chọn, app cũ bỏ qua; null → app dùng hình minh họa.</param>
public sealed record PackPick(Guid OfferId, Guid ListingId, string ListingName, int Packs, decimal PackQuantity, string Unit, long UnitPriceVnd, long CostVnd, string? Url,
    string? ImageUrl = null);

public sealed record BasketLine(
    string ProductKey,
    string Name,
    decimal Need,
    string Unit,
    bool Required,
    string Status, // ok | estimate | missing
    IReadOnlyList<PackPick> Picks,
    long CostVnd,
    decimal Leftover,
    bool Reference,
    IReadOnlyList<string> Notes,
    IReadOnlyList<PackPick> Alternatives);

public sealed record StoreBasket(
    StoreInfo Store,
    IReadOnlyList<BasketLine> Lines,
    long CertainTotalVnd,
    long EstimateTotalVnd,
    long ReserveVnd,
    long RemainingVnd,
    int Covered,
    int RequiredMissing,
    int OptionalMissing,
    bool Complete,
    bool WithinBudget,
    bool IsReference,
    IReadOnlyList<string> ReferenceReasons,
    DateTimeOffset? OldestPriceAt,
    IReadOnlySet<string> Sources);

public sealed record BasketResult(IReadOnlyList<StoreBasket> Stores, long ReserveVnd, long? MinShortfallVnd, string Verdict);

/// <summary>
/// Gợi ý giỏ theo ngân sách, tính RIÊNG từng cửa hàng (không ghép chi nhánh). Với mỗi nguyên liệu: xét các gói hợp lệ cùng đơn vị,
/// mọi cách mua 1 loại gói hoặc ghép 2 loại gói đủ lượng; chọn rẻ nhất, hoà thì ít dư hơn, rồi ít gói hơn.
/// Không quy đổi bó ↔ gram, không dùng giá combo / hội viên cho hàng lẻ, hết hàng / hết hạn ưu đãi bị loại.
/// Hàng cân ký chưa có bước cân → tạm tính, không vào tổng chắc chắn.
/// Xếp hạng: giỏ đủ món trước (theo tổng tạm tính tăng dần), giỏ thiếu món luôn sau.
/// </summary>
public static class BasketOptimizer
{
    public const int MaxAlternatives = 5;
    private const int MaxPacks = 60;

    public static long ReserveOf(long budget, int pct) => pct <= 0 ? 0 : (long)Math.Ceiling(budget * (decimal)pct / 100m);

    public static BasketResult Suggest(BasketRequest req, IReadOnlyList<StoreInfo> stores, IReadOnlyList<OfferCandidate> offers)
    {
        var reserve = ReserveOf(req.BudgetVnd, req.ReservePercent);
        var byStore = offers.GroupBy(o => o.StoreId).ToDictionary(g => g.Key, g => g.ToList());
        var baskets = new List<StoreBasket>();
        foreach (var s in stores)
            baskets.Add(BuildStore(req, s, byStore.GetValueOrDefault(s.StoreId) ?? [], reserve));

        var ordered = baskets
            .OrderBy(b => b.Complete ? 0 : 1)
            .ThenBy(b => b.RequiredMissing)
            .ThenBy(b => b.EstimateTotalVnd)
            .ThenBy(b => b.Store.StoreName, StringComparer.Ordinal)
            .ToList();

        var complete = ordered.Where(b => b.Complete).ToList();
        long? shortfall = null;
        string verdict;
        if (complete.Count == 0) verdict = req.Needs.Count == 0 ? "empty" : "insufficient_data";
        else if (complete.Any(b => b.WithinBudget)) verdict = "ok";
        else
        {
            shortfall = complete.Min(b => -b.RemainingVnd);
            verdict = "over_budget";
        }
        return new BasketResult(ordered, reserve, shortfall, verdict);
    }

    public static StoreBasket BuildStore(BasketRequest req, StoreInfo store, IReadOnlyList<OfferCandidate> offers, long reserve)
    {
        var lines = new List<BasketLine>();
        var refReasons = new HashSet<string>();
        if (!store.BranchVerified) refReasons.Add("Giá chung của nguồn, chưa xác minh đúng chi nhánh");
        DateTimeOffset? oldest = null;

        foreach (var need in req.Needs)
        {
            var line = BuildLine(req, need, offers.Where(o => o.ProductKey == need.ProductKey).ToList());
            lines.Add(line);
            foreach (var p in line.Picks)
            {
                var o = offers.First(x => x.OfferId == p.OfferId);
                if (oldest is null || o.ConfirmedAt < oldest) oldest = o.ConfirmedAt;
                if (req.Now - o.ConfirmedAt > req.StaleAfter) refReasons.Add("Có giá đã cũ hơn 24 giờ");
                if (o.Availability != GroceryConst.Avail.InStock) refReasons.Add("Chưa biết tình trạng còn hàng");
            }
            if (line.Status == "estimate") refReasons.Add("Có hàng cân ký chỉ tạm tính");
        }

        var certain = lines.Where(l => l.Status == "ok").Sum(l => l.CostVnd);
        var estimate = lines.Where(l => l.Status is "ok" or "estimate").Sum(l => l.CostVnd);
        var reqMissing = lines.Count(l => l.Required && l.Status == "missing");
        var optMissing = lines.Count(l => !l.Required && l.Status == "missing");
        var remaining = req.BudgetVnd - reserve - estimate;
        var complete = reqMissing == 0 && lines.Count > 0;
        return new StoreBasket(store, lines, certain, estimate, reserve, remaining, lines.Count(l => l.Status != "missing"), reqMissing, optMissing,
            complete, complete && remaining >= 0, refReasons.Count > 0, [.. refReasons.Order()], oldest, new HashSet<string> { store.SourceKey });
    }

    /// <summary>Lý do một giá KHÔNG được dùng (null = dùng được).</summary>
    public static string? Reject(OfferCandidate o, string unit, DateTimeOffset now, ISet<Guid>? excluded)
    {
        if (excluded?.Contains(o.ListingId) == true) return "Bạn đã loại sản phẩm này";
        if (o.PriceVnd <= 0) return "Chưa có giá";
        if (o.Availability == GroceryConst.Avail.OutOfStock) return "Hết hàng";
        if (o.PriceType is GroceryConst.PriceTypes.Combo or GroceryConst.PriceTypes.Member) return "Giá combo / hội viên không áp cho hàng lẻ";
        if (o.PriceType == GroceryConst.PriceTypes.Condition) return "Giá có điều kiện chưa xác minh được — không dùng làm giá mua";
        if (o.ValidUntil is { } vu && vu <= now) return "Ưu đãi đã hết hạn";
        if (o.PackQuantity is not { } q || q <= 0 || o.PackUnit is null) return "Thiếu quy cách";
        if (o.PackUnit != unit) return "Khác đơn vị";
        return null;
    }

    private static BasketLine BuildLine(BasketRequest req, NeedLine need, List<OfferCandidate> cands)
    {
        var notes = new List<string>();
        // Ưu đãi hết hạn: giá thường còn hợp lệ của cùng sản phẩm thay thế (đã nằm trong cands); giá ưu đãi hết hạn bị loại ở Reject.
        var usable = new List<OfferCandidate>();
        foreach (var o in cands)
        {
            if (need.LockedListingId is { } locked && o.ListingId != locked) continue;
            var why = Reject(o, need.Unit, req.Now, req.ExcludedListings);
            if (why is null) usable.Add(o);
        }
        // Cùng một sản phẩm có cả giá thường và giá ưu đãi còn hạn → giữ giá thấp hơn
        usable = usable.GroupBy(o => o.ListingId).Select(g => g.OrderBy(o => o.PriceVnd).First()).ToList();
        if (need.Amount <= 0)
            return new BasketLine(need.ProductKey, need.Name, 0, need.Unit, need.Required, "ok", [], 0, 0, false, ["Đã có sẵn"], []);

        var exact = usable.Where(o => !o.IsWeighed).ToList();
        var options = Enumerate(need.Amount, exact).OrderBy(x => x.Cost).ThenBy(x => x.Leftover).ThenBy(x => x.Packs).ToList();
        if (options.Count > 0)
        {
            var best = options[0];
            var alts = exact
                .Select(o => Single(need.Amount, o))
                .Where(a => a.Picks[0].ListingId != best.Picks[0].ListingId || best.Picks.Count > 1)
                .OrderBy(a => a.Cost).Take(MaxAlternatives).Select(a => a.Picks[0]).ToList();
            var reference = best.Picks.Any(p => cands.First(c => c.OfferId == p.OfferId) is var c
                && (c.Availability != GroceryConst.Avail.InStock || req.Now - c.ConfirmedAt > req.StaleAfter));
            if (best.Leftover > 0) notes.Add($"Dư {Fmt(best.Leftover)} {UnitLabel(need.Unit)} do mua nguyên gói");
            return new BasketLine(need.ProductKey, need.Name, need.Amount, need.Unit, need.Required, "ok", best.Picks, best.Cost, best.Leftover, reference, notes, alts);
        }

        // Hàng cân ký: tạm tính theo đơn giá / kg, chưa có bước cân tối thiểu → không vào tổng chắc chắn
        var weighed = usable.Where(o => o.IsWeighed && need.Unit == GroceryConst.Units.Gram).OrderBy(o => o.PriceVnd).FirstOrDefault();
        if (weighed is not null)
        {
            var cost = (long)Math.Ceiling(need.Amount / weighed.PackQuantity!.Value * weighed.PriceVnd);
            notes.Add($"Hàng cân ký {TxtVnd(weighed.PriceVnd)}/{Fmt(weighed.PackQuantity!.Value)} g — tạm tính, số thật theo lần cân");
            var pick = new PackPick(weighed.OfferId, weighed.ListingId, weighed.ListingName, 1, need.Amount, need.Unit, weighed.PriceVnd, cost, weighed.Url);
            return new BasketLine(need.ProductKey, need.Name, need.Amount, need.Unit, need.Required, "estimate", [pick], cost, 0, true, notes, []);
        }

        if (cands.Count == 0) notes.Add("Cửa hàng chưa có dữ liệu cho món này");
        else
        {
            var reasons = cands.Select(o => Reject(o, need.Unit, req.Now, req.ExcludedListings) ?? (need.LockedListingId is not null ? "Không phải sản phẩm đã khoá" : "Không dùng được"))
                .Distinct().Take(3);
            notes.Add("Không có lựa chọn hợp lệ: " + string.Join("; ", reasons));
        }
        return new BasketLine(need.ProductKey, need.Name, need.Amount, need.Unit, need.Required, "missing", [], 0, 0, false, notes, []);
    }

    private sealed record Option(IReadOnlyList<PackPick> Picks, long Cost, decimal Leftover, int Packs);

    private static Option Single(decimal need, OfferCandidate o)
    {
        var q = o.PackQuantity!.Value;
        var n = (int)Math.Min(MaxPacks, Math.Ceiling(need / q));
        var pick = new PackPick(o.OfferId, o.ListingId, o.ListingName, n, q, o.PackUnit!, o.PriceVnd, n * o.PriceVnd, o.Url);
        return new Option([pick], n * o.PriceVnd, n * q - need, n);
    }

    private static IEnumerable<Option> Enumerate(decimal need, List<OfferCandidate> cands)
    {
        foreach (var o in cands)
        {
            var s = Single(need, o);
            if (s.Picks[0].Packs * o.PackQuantity!.Value >= need) yield return s;
        }
        // Ghép 2 loại gói: a gói loại i + đủ phần còn lại bằng loại j
        for (var i = 0; i < cands.Count; i++)
        for (var j = 0; j < cands.Count; j++)
        {
            if (i == j) continue;
            var qi = cands[i].PackQuantity!.Value;
            var qj = cands[j].PackQuantity!.Value;
            var maxA = (int)Math.Min(MaxPacks, Math.Ceiling(need / qi));
            for (var a = 1; a < maxA; a++)
            {
                var rest = need - a * qi;
                if (rest <= 0) break;
                var b = (int)Math.Ceiling(rest / qj);
                if (b < 1 || b > MaxPacks) continue;
                var cost = a * cands[i].PriceVnd + b * cands[j].PriceVnd;
                yield return new Option(
                [
                    new PackPick(cands[i].OfferId, cands[i].ListingId, cands[i].ListingName, a, qi, cands[i].PackUnit!, cands[i].PriceVnd, a * cands[i].PriceVnd, cands[i].Url),
                    new PackPick(cands[j].OfferId, cands[j].ListingId, cands[j].ListingName, b, qj, cands[j].PackUnit!, cands[j].PriceVnd, b * cands[j].PriceVnd, cands[j].Url),
                ], cost, a * qi + b * qj - need, a + b);
            }
        }
    }

    /// <summary>Số bữa tối đa (1..maxMeals) mà giỏ ĐỦ MÓN tại cửa hàng vẫn trong ngân sách sau dự phòng; 0 = không bữa nào.</summary>
    public static int MaxMealsAffordable(Func<int, BasketRequest> requestForMeals, StoreInfo store, IReadOnlyList<OfferCandidate> offers, int maxMeals = 30)
    {
        var best = 0;
        for (var m = 1; m <= maxMeals; m++)
        {
            var r = requestForMeals(m);
            var b = BuildStore(r, store, offers, ReserveOf(r.BudgetVnd, r.ReservePercent));
            if (!b.WithinBudget) break;
            best = m;
        }
        return best;
    }

    public static string UnitLabel(string unit) => unit switch
    {
        GroceryConst.Units.Piece => "quả/cái",
        GroceryConst.Units.Gram => "g",
        GroceryConst.Units.Ml => "ml",
        GroceryConst.Units.Bunch => "bó",
        _ => unit,
    };

    private static string Fmt(decimal d) => d == decimal.Truncate(d) ? ((long)d).ToString() : d.ToString("0.##");
    private static string TxtVnd(long v) => GroceryText.Vnd(v);
}
