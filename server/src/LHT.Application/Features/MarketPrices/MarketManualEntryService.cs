using LHT.Application.Abstractions;
using LHT.Application.Common;
using LHT.Domain.Entities;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Logging;

namespace LHT.Application.Features.MarketPrices;

public sealed record ManualEntryItem(string Code, string? Region, string Side, decimal Value);

/// <param name="PublishedAt">Giờ nguồn công bố bảng giá (null = không rõ → chỉ ghi giờ máy chủ nhận).</param>
/// <param name="EffectiveAt">Giờ giá bắt đầu áp dụng (xăng dầu điều chỉnh theo kỳ; có thể ở tương lai → "sắp áp dụng").</param>
/// <param name="ConfirmDeviation">Đã xác nhận các giá lệch nhiều so với lần trước.</param>
public sealed record ManualEntryRequest(
    string Kind,
    string Source,
    DateTimeOffset? PublishedAt,
    DateTimeOffset? EffectiveAt,
    List<ManualEntryItem> Items,
    bool ConfirmDeviation = false);

public sealed record ManualDeviationDto(string Code, string? Region, string Side, decimal Previous, decimal Value, decimal Pct);

public sealed record ManualEntryResult(bool Saved, int Inserted, int Unchanged, IReadOnlyList<ManualDeviationDto> Deviations);

public sealed record ManualLastDto(decimal Value, DateTimeOffset At, DateTimeOffset? EffectiveAt);

public sealed record ManualProductDto(
    string Source,
    string Code,
    string Name,
    string? Region,
    string Unit,
    IReadOnlyList<string> Sides,
    bool Active,
    IReadOnlyDictionary<string, ManualLastDto> Last);

public sealed record ManualFormDto(
    string Kind,
    bool Enabled,
    decimal MaxDeviationPct,
    IReadOnlyList<MarketSourceDto> Sources,
    IReadOnlyList<ManualProductDto> Products);

/// <summary>
/// Quản trị viên nhập giá vàng / xăng dầu theo bảng công bố chính thức (nguồn chưa có API được phép tích hợp).
/// - Chỉ nhận sản phẩm, vùng, loại giá có trong danh mục cấu hình máy chủ; giá &gt; 0.
/// - Giá lệch quá MaxDeviationPct so với lần trước cùng chuỗi → không lưu, trả danh sách để xác nhận lại (chống gõ nhầm).
/// - Ghi lịch sử chỉ thêm, giá không đổi không sinh dòng; app hiện nhãn "quản trị viên nhập theo bảng công bố …".
/// </summary>
public sealed class MarketManualEntryService(
    IAppDbContext db,
    IEnumerable<IMarketQuoteProvider> providers,
    MarketConfig config,
    MarketRefreshService refresh,
    TimeProvider clock,
    ILogger<MarketManualEntryService> log)
{
    private static GoodsOptions Group(MarketPricesOptions o, string kind) => kind switch
    {
        MarketKinds.Gold => o.Gold,
        MarketKinds.Fuel => o.Fuel,
        _ => throw new AppException(ErrorCodes.Validation, "Chỉ nhập tay được giá vàng hoặc xăng dầu"),
    };

    private IEnumerable<IMarketQuoteProvider> ManualSources(GoodsOptions g, string kind)
        => providers.Where(p => p.IsManual && p.Kind == kind && g.Sources.Contains(p.SourceKey, StringComparer.OrdinalIgnoreCase));

    public async Task<ManualFormDto> GetFormAsync(string kind, CancellationToken ct)
    {
        var o = config.Current;
        var g = Group(o, kind);
        var sources = ManualSources(g, kind).ToList();
        var keys = new List<(MarketProductOptions P, string? Region, string Key)>();
        foreach (var p in g.Products.Where(p => sources.Any(s => s.SourceKey == p.Source)))
            foreach (var r in p.Regions.Count == 0 ? [null] : p.Regions.Select(x => (string?)x))
                keys.Add((p, r, MarketRefreshService.KeyOf(kind, p.Source, p.Code, r)));

        var allKeys = keys.Select(k => k.Key).ToList();
        var insts = await db.Set<MarketInstrument>().AsNoTracking().Where(i => allKeys.Contains(i.Key)).ToListAsync(ct);
        var ids = insts.Select(i => i.Id).ToList();
        var last = await db.Set<MarketQuote>().AsNoTracking()
            .Where(q => ids.Contains(q.InstrumentId))
            .GroupBy(q => new { q.InstrumentId, q.Side })
            .Select(x => x.OrderByDescending(q => q.ObservedAt).First())
            .ToListAsync(ct);

        var products = keys.Select(k =>
        {
            var inst = insts.FirstOrDefault(i => i.Key == k.Key && i.Unit == k.P.Unit);
            var lastBySide = inst is null
                ? new Dictionary<string, ManualLastDto>()
                : last.Where(q => q.InstrumentId == inst.Id).ToDictionary(q => q.Side, q => new ManualLastDto(q.Value, q.PublishedAt ?? q.ObservedAt, q.EffectiveAt));
            return new ManualProductDto(k.P.Source, k.P.Code, k.P.Name, k.Region, k.P.Unit, k.P.Sides, k.P.Active, lastBySide);
        }).ToList();

        return new ManualFormDto(kind, o.Enabled && g.Enabled, g.MaxDeviationPct,
            sources.Select(s => new MarketSourceDto(s.SourceKey, s.DisplayName, s.SourceUrl, s.Attribution, false)).ToList(), products);
    }

    public async Task<ManualEntryResult> SubmitAsync(ManualEntryRequest req, Guid userId, CancellationToken ct)
    {
        var o = config.Current;
        var g = Group(o, req.Kind);
        if (!o.Enabled || !g.Enabled) throw new AppException(ErrorCodes.Validation, "Máy chủ chưa bật nhóm này");
        var provider = ManualSources(g, req.Kind).FirstOrDefault(p => p.SourceKey.Equals(req.Source, StringComparison.OrdinalIgnoreCase))
            ?? throw new AppException(ErrorCodes.Validation, "Nguồn không có trong cấu hình hoặc không nhận nhập tay");
        var items = req.Items ?? [];
        if (items.Count == 0) throw new AppException(ErrorCodes.Validation, "Chưa nhập giá nào");
        if (items.Count > 500) throw new AppException(ErrorCodes.Validation, "Tối đa 500 giá mỗi lần");

        var now = clock.GetUtcNow();
        if (req.PublishedAt is { } pub && (pub > now.AddMinutes(5) || pub < now.AddDays(-30)))
            throw new AppException(ErrorCodes.Validation, "Giờ công bố phải trong 30 ngày gần đây và không ở tương lai");
        if (req.EffectiveAt is { } eff && (eff < now.AddDays(-30) || eff > now.AddDays(30)))
            throw new AppException(ErrorCodes.Validation, "Giờ áp dụng phải trong khoảng ±30 ngày");

        // Kiểm tra từng dòng theo danh mục
        var catalog = g.Products.Where(p => p.Source == provider.SourceKey).ToDictionary(p => p.Code, StringComparer.OrdinalIgnoreCase);
        var errors = new List<string>();
        var rows = new List<MarketRow>();
        var seen = new HashSet<string>();
        foreach (var it in items)
        {
            var label = $"{it.Code}{(it.Region is null ? "" : $" vùng {it.Region}")} {it.Side}";
            if (!catalog.TryGetValue(it.Code ?? "", out var p)) { errors.Add($"{label}: không có trong danh mục"); continue; }
            if (!p.Active) { errors.Add($"{label}: sản phẩm đã ngừng niêm yết"); continue; }
            var region = string.IsNullOrWhiteSpace(it.Region) ? null : it.Region.Trim();
            if (p.Regions.Count == 0 ? region is not null : region is null || !p.Regions.Contains(region)) { errors.Add($"{label}: vùng không hợp lệ"); continue; }
            if (!p.Sides.Contains(it.Side)) { errors.Add($"{label}: loại giá không hợp lệ"); continue; }
            if (it.Value <= 0 || it.Value >= 1_000_000_000_000m) { errors.Add($"{label}: giá phải lớn hơn 0"); continue; }
            if (!seen.Add($"{p.Code}|{region}|{it.Side}")) { errors.Add($"{label}: trùng dòng"); continue; }
            rows.Add(new MarketRow(p.Code, it.Side, it.Value, p.Name, region, 1, req.EffectiveAt, p.Unit));
        }
        if (errors.Count > 0) throw AppException.Validation(errors, "Dữ liệu nhập chưa hợp lệ: " + string.Join("; ", errors.Take(3)) + (errors.Count > 3 ? $" (+{errors.Count - 3})" : ""));

        // Đơn vị đã đổi so với lịch sử → không ghép chuỗi khác đơn vị
        var keys = rows.Select(r => MarketRefreshService.KeyOf(req.Kind, provider.SourceKey, r.ProductCode, r.Region)).Distinct().ToList();
        var insts = await db.Set<MarketInstrument>().AsNoTracking().Where(i => keys.Contains(i.Key)).ToListAsync(ct);
        foreach (var i in insts)
        {
            var unit = catalog[i.ProductCode].Unit;
            if (i.Unit != unit)
                errors.Add($"{i.ProductCode}: đơn vị cấu hình ({unit}) khác lịch sử ({i.Unit}) — dùng mã sản phẩm mới khi đổi đơn vị");
        }
        if (errors.Count > 0) throw AppException.Validation(errors, "Dữ liệu nhập chưa hợp lệ: " + string.Join("; ", errors.Take(3)) + (errors.Count > 3 ? $" (+{errors.Count - 3})" : ""));

        // So với giá gần nhất cùng chuỗi
        var ids = insts.Select(i => i.Id).ToList();
        var last = await db.Set<MarketQuote>().AsNoTracking()
            .Where(q => ids.Contains(q.InstrumentId))
            .GroupBy(q => new { q.InstrumentId, q.Side })
            .Select(x => x.OrderByDescending(q => q.ObservedAt).First())
            .ToListAsync(ct);
        var lastOf = last.Join(insts, q => q.InstrumentId, i => i.Id, (q, i) => (i.Key, q.Side, q.Value)).ToDictionary(x => (x.Key, x.Side), x => x.Value);
        var deviations = new List<ManualDeviationDto>();
        var unchanged = 0;
        foreach (var r in rows)
        {
            if (!lastOf.TryGetValue((MarketRefreshService.KeyOf(req.Kind, provider.SourceKey, r.ProductCode, r.Region), r.Side), out var prev)) continue;
            if (prev == r.Value) { unchanged++; continue; }
            var pct = Math.Round((r.Value / prev - 1) * 100, 2);
            if (Math.Abs(pct) > g.MaxDeviationPct) deviations.Add(new(r.ProductCode, r.Region, r.Side, prev, r.Value, pct));
        }
        if (deviations.Count > 0 && !req.ConfirmDeviation) return new ManualEntryResult(false, 0, unchanged, deviations);

        var batch = new MarketBatch(rows, req.PublishedAt, $"admin:{userId:N}:{now:yyyyMMddHHmmss}", now);
        var inserted = await refresh.PersistManualAsync(provider, batch, rows, ct);
        log.LogInformation("Quản trị viên {UserId} nhập {Count} giá {Kind}/{Source}: thêm {Inserted}, lệch nhiều {Deviations}",
            userId, rows.Count, req.Kind, provider.SourceKey, inserted, deviations.Count);
        return new ManualEntryResult(true, inserted, unchanged, deviations);
    }
}
